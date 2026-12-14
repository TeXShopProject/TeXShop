// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLibraryRepair.h"
#import "TSThemeSystemColor.h"
#import <libproc.h>
#import <stdio.h>
#import <sys/stat.h>

static NSString *const TSLibraryFolder = @"~/Library/TeXShop";
NSTimeInterval TSLibraryQuietSeconds = 5;

static id PropertyList(NSData *data)
{
    if (!data.length) return nil;
    @try { return [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL]; }
    @catch (NSException *exception) { return nil; }
}

TSLibraryFileCheck TSLibraryDictionaryCheck(void)
{
    return ^BOOL(NSData *data, NSData *bundled) { return [PropertyList(data) isKindOfClass:NSDictionary.class]; };
}

static BOOL AllOfClass(NSArray *array, Class class)
{
    for (id item in array) if (![item isKindOfClass:class]) return NO;
    return YES;
}

TSLibraryFileCheck TSLibraryShapeOfBundledCheck(NSSet<NSString *> *anyLength)
{
    return ^BOOL(NSData *data, NSData *bundled) {
        NSDictionary *mine = PropertyList(data), *theirs = PropertyList(bundled);
        if (![mine isKindOfClass:NSDictionary.class]) return NO;
        if (![theirs isKindOfClass:NSDictionary.class]) return YES;
        for (id key in theirs) {
            id expected = theirs[key], value = mine[key];
            if ([expected isKindOfClass:NSArray.class]) {
                // The panels read most arrays at fixed positions; the ones in anyLength they read as far as they go.
                if (![value isKindOfClass:NSArray.class]) return NO;
                if (![anyLength containsObject:key] && [value count] < [expected count]) return NO;
                Class element = [[expected firstObject] isKindOfClass:NSString.class] ? NSString.class : nil;
                if (element && !AllOfClass(value, element)) return NO;
            }
            if ([expected isKindOfClass:NSDictionary.class] && ![value isKindOfClass:NSDictionary.class]) return NO;
        }
        return YES;
    };
}

// Each item as the Macros menu reads it: a dictionary with a name, its content and key as strings, and a submenu
// of such items.
static BOOL MacroItems(id items, NSUInteger depth)
{
    if (![items isKindOfClass:NSArray.class] || depth > 64) return NO;
    for (NSDictionary *item in items) {
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"name"] isKindOfClass:NSString.class]) return NO;
        for (NSString *key in @[@"content", @"key"])
            if (item[key] && ![item[key] isKindOfClass:NSString.class]) return NO;
        if (item[@"submenu"] && !MacroItems(item[@"submenu"], depth + 1)) return NO;
    }
    return YES;
}

TSLibraryFileCheck TSLibraryMacrosCheck(void)
{
    return ^BOOL(NSData *data, NSData *bundled) {
        NSDictionary *macros = PropertyList(data);
        if (![macros isKindOfClass:NSDictionary.class]) return NO;
        return macros[@"submenu"] == nil || MacroItems(macros[@"submenu"], 0);
    };
}

TSLibraryFileCheck TSLibraryStringDictionaryCheck(void)
{
    return ^BOOL(NSData *data, NSData *bundled) {
        NSDictionary *dict = PropertyList(data);
        if (![dict isKindOfClass:NSDictionary.class]) return NO;
        for (id key in dict)
            if (![key isKindOfClass:NSString.class] || ![dict[key] isKindOfClass:NSString.class]) return NO;
        return YES;
    };
}

TSLibraryFileCheck TSLibraryThemeCheck(void)
{
    return ^BOOL(NSData *data, NSData *bundled) {
        NSDictionary *theme = PropertyList(data);
        if (![theme isKindOfClass:NSDictionary.class]) return NO;
        // A theme of the user's own is checked against TeXShop's Lite theme, wherever it is checked.
        NSDictionary *reference = PropertyList(bundled);
        if (![reference isKindOfClass:NSDictionary.class]) {
            NSString *lite = TSLibraryBundledPath(@"Themes/LiteTheme.plist");
            reference = lite ? PropertyList([NSData dataWithContentsOfFile:lite]) : nil;
        }
        if (![reference isKindOfClass:NSDictionary.class]) reference = nil;
        // A color is read as red, green, blue and alpha. A key that the copy inside TeXShop has as a color must be one;
        // any other array must be one too. Keys may be missing (TeXShop has defaults for them). The switches of the
        // cursor and the selection may hold anything: what is not a number is read as if they were missing, so they
        // never make a theme of the user's own go to the backups.
        for (id key in theme) {
            if (TSThemeIsSystemColorSwitch(key)) continue;
            id value = theme[key], expected = reference[key];
            BOOL color = [expected isKindOfClass:NSArray.class] || (expected == nil && [value isKindOfClass:NSArray.class]);
            if (color) {
                if (![value isKindOfClass:NSArray.class] || [value count] < 4 || !AllOfClass(value, NSNumber.class)) return NO;
            } else if (expected && ![value isKindOfClass:[expected class]] && !([expected isKindOfClass:NSString.class] && [value isKindOfClass:NSString.class])) return NO;
        }
        return YES;
    };
}

TSLibraryFileCheck TSLibraryUTF8TextCheck(void)
{
    return ^BOOL(NSData *data, NSData *bundled) { return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] != nil; };
}

TSLibraryFileCheck TSLibraryReadableCheck(void)
{
    return ^BOOL(NSData *data, NSData *bundled) { return YES; };
}

TSLibraryFileCheck TSLibraryNonEmptyCheck(void)
{
    return ^BOOL(NSData *data, NSData *bundled) { return data.length > 0; };
}

NSSet<NSString *> *TSLibraryLaTeXPanelAnyLength(void)
{
    // The Customized buttons are as many as the pairs in the list (TSLaTeXPanelController).
    return [NSSet setWithObject:@"Customized"];
}

NSString *TSLibraryBackupFolder(void)
{
    return [[TSLibraryFolder stringByExpandingTildeInPath] stringByAppendingPathComponent:@"Backups"];
}

NSString *TSLibraryBundledPath(NSString *relativePath)
{
    NSString *resources = NSBundle.mainBundle.resourcePath;
    if (!resources) return nil;
    NSString *path = [[resources stringByAppendingPathComponent:@"TeXShop"] stringByAppendingPathComponent:relativePath];
    BOOL directory = NO;
    return [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] && !directory ? path : nil;
}

NSString *const TSBundledThemesRecordName = @".BundledThemes.plist";
NSString *const TSBundledThemesDeliveredKey = @"Delivered";
NSString *const TSBundledThemesUsersOwnKey = @"UsersOwn";

NSURL *TSLibraryThemesDirectory(void)
{
    return [NSURL fileURLWithPath:[[TSLibraryFolder stringByAppendingPathComponent:@"Themes"] stringByExpandingTildeInPath] isDirectory:YES];
}

NSDictionary<NSString *, NSArray<NSString *> *> *TSBundledThemesRecord(NSURL *directory)
{
    NSData *data = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:TSBundledThemesRecordName]];
    id record = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *lists = [NSMutableDictionary dictionary];
    // A list that is missing (or is not a list) is not known: the Delivered list of a folder without a record is then
    // used (TSDeliverBundledThemes).
    for (NSString *key in @[TSBundledThemesDeliveredKey, TSBundledThemesUsersOwnKey]) {
        id value = record[key];
        if (![value isKindOfClass:NSArray.class]) continue;
        // The Lite and Dark themes are TeXShop's, whatever the record says: TeXShop makes them again whenever they are
        // missing.
        BOOL own = [key isEqualToString:TSBundledThemesUsersOwnKey];
        NSMutableArray *names = [NSMutableArray array];
        for (id name in value)
            if ([name isKindOfClass:NSString.class] && !(own && TSLibraryThemeNamesContain(@[@"LiteTheme", @"DarkTheme"], name))) [names addObject:name];
        lists[key] = names;
    }
    return lists;
}

BOOL TSLibraryErrorIsMissingFile(NSError *_Nullable error)
{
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

// Whether a file looked up in the folder and not found is not there: NO when the folder is a link whose target is away
// now, or is reached through one. A folder whose attributes cannot be read is there (the lookup got through it), and so is
// one taken away from a folder that is there (its files are gone with it).
static BOOL TSLibraryFolderIsReached(NSString *folder)
{
    NSString *current = folder;
    while (current.length > 0) {
        struct stat info;
        if (stat(current.fileSystemRepresentation, &info) == 0)
            return S_ISDIR(info.st_mode);
        if (errno == EACCES)
            return YES;
        if (errno != ENOENT)
            return NO;
        // Not found: a link whose target is away, or nothing there (then the folder it was in tells).
        if (lstat(current.fileSystemRepresentation, &info) == 0 || errno != ENOENT)
            return NO;
        NSString *up = current.stringByDeletingLastPathComponent;
        if ([up isEqualToString:current])
            return NO;
        current = up;
    }
    return NO;
}

BOOL TSLibraryPathIsMissing(NSString *path)
{
    NSError *error = nil;
    if ([NSFileManager.defaultManager attributesOfItemAtPath:path error:&error] != nil || !TSLibraryErrorIsMissingFile(error))
        return NO;
    return TSLibraryFolderIsReached(path.stringByDeletingLastPathComponent);
}

// The noncharacters of Unicode (U+FDD0 to U+FDEF, and the last two of each plane), which APFS does not take in a name.
static NSCharacterSet *TSLibraryNoncharacters(void)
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

BOOL TSLibraryThemeNameIsFileName(NSString *name)
{
    if (name.length == 0 || [name hasPrefix:@"."] ||
        [name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:"]].location != NSNotFound ||
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [name rangeOfCharacterFromSet:TSLibraryNoncharacters()].location != NSNotFound)
        return NO;
    NSString *_Nullable filename = [name stringByAppendingPathExtension:@"plist"];
    return filename != nil && filename.precomposedStringWithCanonicalMapping.length <= NAME_MAX;
}

static BOOL TSLibraryNamesAreList(id _Nullable value)
{
    if (value == nil || ![value isKindOfClass:NSArray.class])
        return NO;
    NSArray *items = value;
    for (id item in items) {
        if (![item isKindOfClass:NSString.class])
            return NO;
        NSString *name = item;
        if (!TSLibraryThemeNameIsFileName(name))
            return NO;
    }
    return YES;
}

// Whether a record is one TeXShop writes: a dictionary with no other key than its two lists, whose list of the user's
// own names is a list of names of themes' files, and whose Delivered list, if it has one, is too. Anything else says nothing sure about whose the names are.
static BOOL TSLibraryRecordIsUnderstood(id _Nullable record)
{
    if (record == nil || ![record isKindOfClass:NSDictionary.class])
        return NO;
    NSDictionary *lists = record;
    for (id key in lists)
        if (![key isEqual:TSBundledThemesDeliveredKey] && ![key isEqual:TSBundledThemesUsersOwnKey])
            return NO;
    id _Nullable delivered = lists[TSBundledThemesDeliveredKey];
    return TSLibraryNamesAreList(lists[TSBundledThemesUsersOwnKey]) && (delivered == nil || TSLibraryNamesAreList(delivered));
}

// The number of keys in a record's XML: each <key> element, also one whose start tag has white space before its end (in
// a name, '<' is written as an entity).
static NSUInteger TSLibraryRecordKeyCount(NSData *bytes)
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

BOOL TSBundledThemesRecordIsUnreadable(NSURL *directory)
{
    // Told by the error of the read itself: a record whose attributes cannot be read either is not taken as missing,
    // nor is a link to a record that is not there now.
    NSURL *url = [directory URLByAppendingPathComponent:TSBundledThemesRecordName];
    // A record that is a link is not kept by TeXShop (writing it would put a file in place of the link): it is taken as
    // one that cannot be read, even when its target can.
    NSDictionary<NSFileAttributeKey, id> *_Nullable attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path ?: @"" error:NULL];
    if (attributes != nil) {
        NSDictionary<NSFileAttributeKey, id> *found = attributes;
        if ([NSFileTypeSymbolicLink isEqual:found[NSFileType]])
            return YES;
    }
    NSError *error = nil;
    NSData *_Nullable data = [NSData dataWithContentsOfURL:url options:0 error:&error];
    if (data != nil) {
        // One that cannot be understood is held as one that cannot be read: whose the names were is not known, and it
        // is not written over.
        // So is one not written as TeXShop writes it: in XML, with each key once (one given twice is read once).
        NSData *bytes = data;
        id _Nullable record = [NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListImmutable format:NULL error:NULL];
        if (!TSLibraryRecordIsUnderstood(record))
            return YES;
        // The whole file is one XML document (Foundation reads a property list that is followed by more, and one in
        // another format).
        if (![[[NSXMLParser alloc] initWithData:bytes] parse])
            return YES;
        NSDictionary *lists = record;
        return TSLibraryRecordKeyCount(bytes) != lists.count;
    }
    return !(TSLibraryErrorIsMissingFile(error) && TSLibraryPathIsMissing(url.path ?: @""));
}

BOOL TSBundledThemeNameIsUsersOwnInDirectory(NSString *title, NSURL *directory)
{
    if (title.length == 0 || TSLibraryThemeNamesContain(@[@"LiteTheme", @"DarkTheme"], title)) return NO;
    if (TSBundledThemesRecordIsUnreadable(directory)) return YES;
    NSDictionary<NSString *, NSArray<NSString *> *> *_Nullable record = TSBundledThemesRecord(directory);
    if (record == nil) return NO;
    NSDictionary<NSString *, NSArray<NSString *> *> *lists = record;
    if (TSLibraryThemeNamesContain(lists[TSBundledThemesUsersOwnKey] ?: @[], title)) return YES;
    // A name that a launch has not sorted yet (one not in the Delivered list either, as when the record could not be
    // written then) may be the user's: it is not taken as TeXShop's until a launch has written it down.
    NSArray<NSString *> *_Nullable delivered = lists[TSBundledThemesDeliveredKey];
    return delivered != nil && !TSLibraryThemeNamesContain(delivered ?: @[], title);
}

NSString *TSLibraryThemeNameKey(NSString *name)
{
    // Unicode case folding of the decomposed name, as APFS compares names (the long s and s, ß and ss are one name).
    return [name.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping;
}

BOOL TSLibraryThemeNamesContain(NSArray *names, NSString *name)
{
    NSString *key = TSLibraryThemeNameKey(name);
    for (id other in names)
        if ([other isKindOfClass:NSString.class] && [TSLibraryThemeNameKey(other) isEqualToString:key])
            return YES;
    return NO;
}

BOOL TSBundledThemeNameIsUsersOwn(NSString *title)
{
    return TSBundledThemeNameIsUsersOwnInDirectory(title, TSLibraryThemesDirectory());
}

NSString *TSBundledThemePath(NSString *title)
{
    if (title.length == 0 || [title containsString:@"/"] || TSBundledThemeNameIsUsersOwn(title))
        return nil;
    return TSLibraryBundledPath([[@"Themes" stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"]);
}

// The file a path stands for: where a symbolic link points (even when nothing is there yet), else the path itself.
// Nil for a chain of links that loops or is longer than the system follows (MAXSYMLINKS): nothing is written then.
static NSString *Destination(NSString *path)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *current = path;
    for (NSUInteger hops = 0; hops <= 32; hops++) {
        NSDictionary *attributes = [fm attributesOfItemAtPath:current error:NULL];
        if (![attributes[NSFileType] isEqual:NSFileTypeSymbolicLink]) return current;
        NSString *target = [fm destinationOfSymbolicLinkAtPath:current error:NULL];
        if (!target) return nil;
        current = target.isAbsolutePath ? target : [[current stringByDeletingLastPathComponent] stringByAppendingPathComponent:target];
        current = current.stringByStandardizingPath;
    }
    return nil;
}

// Puts `data` at `file` only if nothing is there when it lands: the copy is written next to it and renamed with
// RENAME_EXCL, so a file that another application creates meanwhile is never replaced. Returns whether it was put.
static BOOL PlaceIfAbsent(NSData *data, NSString *file)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *temporary = [file.stringByDeletingLastPathComponent stringByAppendingPathComponent:
                           [NSString stringWithFormat:@".%@.TeXShop-%@", file.lastPathComponent, NSUUID.UUID.UUIDString]];
    if (![data writeToFile:temporary options:0 error:NULL]) return NO;
    BOOL placed = renamex_np(temporary.fileSystemRepresentation, file.fileSystemRepresentation, RENAME_EXCL) == 0;
    if (!placed) [fm removeItemAtPath:temporary error:NULL];
    return placed;
}

// Whether another process has the file open (an application may be writing it in place).
static BOOL OpenElsewhere(NSString *file)
{
    int size = proc_listpidspath(PROC_ALL_PIDS, 0, file.fileSystemRepresentation, PROC_LISTPIDSPATH_EXCLUDE_EVTONLY, NULL, 0);
    if (size <= 0) return NO;
    NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)size + 64 * sizeof(pid_t)];
    int bytes = proc_listpidspath(PROC_ALL_PIDS, 0, file.fileSystemRepresentation, PROC_LISTPIDSPATH_EXCLUDE_EVTONLY, buffer.mutableBytes, (int)buffer.length);
    const pid_t *pids = buffer.bytes;
    for (int i = 0; i < bytes / (int)sizeof(pid_t); i++)
        if (pids[i] > 0 && pids[i] != getpid()) return YES;
    return NO;
}

// Where a damaged file goes: ~/Library/TeXShop/Backups/<date of this run>/<its path below ~/Library/TeXShop>, with a
// number added when that name is taken. Nil when the folder cannot be made.
static NSString *BackupTarget(NSString *path)
{
    static NSString *session;
    if (!session) {
        NSDateFormatter *format = [NSDateFormatter new];
        format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        format.dateFormat = @"yyyy-MM-dd HH.mm.ss";
        session = [format stringFromDate:NSDate.date];
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *library = [TSLibraryFolder stringByExpandingTildeInPath].stringByStandardizingPath;
    NSString *standard = path.stringByStandardizingPath;
    NSString *name = [standard hasPrefix:[library stringByAppendingString:@"/"]] ? [standard substringFromIndex:library.length + 1] : standard.lastPathComponent;
    NSString *target = [[TSLibraryBackupFolder() stringByAppendingPathComponent:session] stringByAppendingPathComponent:name];
    if (![fm createDirectoryAtPath:target.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL]) return nil;
    for (NSUInteger n = 2; [fm attributesOfItemAtPath:target error:NULL] && n < 100; n++)
        target = [NSString stringWithFormat:@"%@ %lu%@%@", target.stringByDeletingPathExtension, (unsigned long)n,
                  path.pathExtension.length ? @"." : @"", path.pathExtension];
    return target;
}

NSString *TSLibraryBackupTarget(NSString *path)
{
    return BackupTarget(path);
}

// Takes the damaged file (or folder) away from `file` into the backups, but only if it is still the one that was
// judged damaged: the same file number, and for a file the same contents and modification date as when it was judged.
// The file itself is moved, never copied and deleted, so whatever another application writes to it at any moment stays
// in it: back where it was if it changed, else in the backups. Returns whether `file` is now free.
static BOOL TakeAwayIfSame(NSString *file, NSNumber *number, NSDate *modified, NSData *contents, NSString **kept)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *target = BackupTarget(file);
    if (!target) return NO;
    NSString *aside = [file.stringByDeletingLastPathComponent stringByAppendingPathComponent:
                       [NSString stringWithFormat:@".%@.TeXShop-%@", file.lastPathComponent, NSUUID.UUID.UUIDString]];
    if (renamex_np(file.fileSystemRepresentation, aside.fileSystemRepresentation, RENAME_EXCL) != 0) return NO;
    NSDictionary *moved = [fm attributesOfItemAtPath:aside error:NULL];
    BOOL same = [moved[NSFileSystemFileNumber] isEqual:number];
    if (same && contents) {
        NSData *now = [NSData dataWithContentsOfFile:aside];
        same = [now isEqualToData:contents] && [moved[NSFileModificationDate] isEqual:modified];
    }
    // Not the one that was judged, or changed since: it goes back where it was.
    if (!same || renamex_np(aside.fileSystemRepresentation, target.fileSystemRepresentation, RENAME_EXCL) != 0) {
        if (renamex_np(aside.fileSystemRepresentation, file.fileSystemRepresentation, RENAME_EXCL) != 0)
            // Yet another file is there by now: this one is kept next to the backups.
            [fm moveItemAtPath:aside toPath:[target stringByAppendingString:@" (saved meanwhile)"] error:NULL];
        return NO;
    }
    if (kept) *kept = target;
    return YES;
}

BOOL TSLibraryRepairFile(NSString *path, NSString *bundledPath, TSLibraryFileCheck check)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *file = Destination(path);
    if (!file) return NO;
    NSData *reference = bundledPath ? [NSData dataWithContentsOfFile:bundledPath] : nil;
    BOOL directory = NO;
    BOOL exists = [fm fileExistsAtPath:file isDirectory:&directory];
    NSData *data = exists && !directory ? [NSData dataWithContentsOfFile:file] : nil;
    if (data && check(data, reference)) return YES;
    NSDictionary *attributes = [fm attributesOfItemAtPath:file error:NULL];
    BOOL damaged = attributes != nil;
    NSString *kept = nil;
    if (damaged) {
        // A file changed in the last seconds may be in the middle of being saved by another application: it is left
        // alone this time (the caller reads TeXShop's copy) and looked at again when it is next read.
        NSDate *modified = attributes[NSFileModificationDate];
        if (modified && fabs(modified.timeIntervalSinceNow) < TSLibraryQuietSeconds) return NO;
        // Nor is a file that changes while it is looked at.
        NSData *again = exists && !directory ? [NSData dataWithContentsOfFile:file] : nil;
        NSDictionary *now = [fm attributesOfItemAtPath:file error:NULL];
        if (!(again == data || [again isEqualToData:data]) || ![now[NSFileModificationDate] isEqual:modified] ||
            ![now[NSFileSystemFileNumber] isEqual:attributes[NSFileSystemFileNumber]]) return NO;
        // Nor is a file another process has open: it may be writing it in place, however long that takes.
        if (OpenElsewhere(file)) return NO;
        if (!TakeAwayIfSame(file, attributes[NSFileSystemFileNumber], modified, data, &kept)) {
            NSLog(@"TeXShop left the damaged %@ as it is (it could not be kept in Backups, or it changed)", path.stringByAbbreviatingWithTildeInPath);
            return TSLibraryFileIsUsable(path, bundledPath, check);
        }
    }
    NSData *bundled = bundledPath ? [NSData dataWithContentsOfFile:bundledPath] : nil;
    if (!bundled) return NO;
    // A file that appears meanwhile is kept, and used if it can be.
    BOOL restored = PlaceIfAbsent(bundled, file);
    // Last, the damaged file in the backups is looked at once more: if another application wrote to it after all, it
    // changes places with TeXShop's copy at once, and TeXShop's copy stays in the backups under a name of its own.
    if (restored && kept && data) {
        NSDictionary *now = [fm attributesOfItemAtPath:kept error:NULL];
        if (![[NSData dataWithContentsOfFile:kept] isEqualToData:data] || ![now[NSFileModificationDate] isEqual:attributes[NSFileModificationDate]]) {
            if (renamex_np(kept.fileSystemRepresentation, file.fileSystemRepresentation, RENAME_SWAP) == 0) {
                // What is in the backups now is TeXShop's copy, or whatever someone writes to it next: it is renamed, never
                // deleted, so that nothing written to it is lost.
                renamex_np(kept.fileSystemRepresentation, [kept stringByAppendingString:@" (TeXShop's copy)"].fileSystemRepresentation, RENAME_EXCL);
                NSLog(@"TeXShop left %@ as another application saved it", path.stringByAbbreviatingWithTildeInPath);
                return TSLibraryFileIsUsable(path, bundledPath, check);
            }
        }
    }
    NSLog(@"TeXShop %@ %@ from its own copy%@", restored ? @"restored" : @"did not restore", path.stringByAbbreviatingWithTildeInPath,
          damaged ? @"; the damaged file is in Backups" : @"");
    return restored || TSLibraryFileIsUsable(path, bundledPath, check);
}

BOOL TSLibraryRestoreMissingFile(NSString *path, NSString *bundledPath, TSLibraryFileCheck check)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *file = Destination(path);
    if (!file) return NO;
    // Something there, usable or not, is not touched while TeXShop runs (it may be being saved): see TSLibraryRepairAll.
    if ([fm attributesOfItemAtPath:file error:NULL]) return TSLibraryFileIsUsable(path, bundledPath, check);
    NSData *bundled = bundledPath ? [NSData dataWithContentsOfFile:bundledPath] : nil;
    if (!bundled) return NO;
    // Never over a file that another application creates meanwhile: that one is kept, and used if it can be.
    if (PlaceIfAbsent(bundled, file)) {
        NSLog(@"TeXShop restored the missing %@ from its own copy", path.stringByAbbreviatingWithTildeInPath);
        return YES;
    }
    return TSLibraryFileIsUsable(path, bundledPath, check);
}

BOOL TSLibraryFileIsUsable(NSString *path, NSString *bundledPath, TSLibraryFileCheck check)
{
    NSString *file = Destination(path);
    BOOL directory = NO;
    if (!file || ![NSFileManager.defaultManager fileExistsAtPath:file isDirectory:&directory] || directory) return NO;
    NSData *data = [NSData dataWithContentsOfFile:file];
    return data && check(data, bundledPath ? [NSData dataWithContentsOfFile:bundledPath] : nil);
}

static void Repair(NSString *relative, TSLibraryFileCheck check)
{
    NSString *path = [[TSLibraryFolder stringByAppendingPathComponent:relative] stringByExpandingTildeInPath];
    TSLibraryRepairFile(path, TSLibraryBundledPath(relative), check);
}

void TSLibraryRepairAll(void)
{
    Repair(@"Macros/Macros_Latex.plist", TSLibraryMacrosCheck());
    Repair(@"LatexPanel/completion.plist", TSLibraryShapeOfBundledCheck(TSLibraryLaTeXPanelAnyLength()));
    Repair(@"MatrixPanel/matrixpanel_1.plist", TSLibraryShapeOfBundledCheck(nil));
    Repair(@"Keyboard/autocompletion.plist", TSLibraryStringDictionaryCheck());
    Repair(@"Menus/KeyEquivalents.plist", TSLibraryDictionaryCheck());
    Repair(@"CommandCompletion/CommandCompletion.txt", TSLibraryReadableCheck());
    Repair(@"CommandCompletion/CommandCompletionXML.txt", TSLibraryReadableCheck());
    Repair(@"Themes/LiteTheme.plist", TSLibraryThemeCheck());
    Repair(@"Themes/DarkTheme.plist", TSLibraryThemeCheck());
    // The themes in use: one that comes with TeXShop is restored; a damaged one of the user's own goes to the backups,
    // and TeXShop then uses its Lite or Dark theme (TSColorSupport).
    for (NSString *key in @[@"DefaultLiteTheme", @"DefaultDarkTheme"]) {
        NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:key];
        if (!name.length || [name containsString:@"/"] || [name isEqual:@"LiteTheme"] || [name isEqual:@"DarkTheme"]) continue;
        NSString *relative = [[@"Themes" stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"plist"];
        NSString *path = [[TSLibraryFolder stringByAppendingPathComponent:relative] stringByExpandingTildeInPath];
        // A theme of the user's own with the name of one of TeXShop's is repaired as the user's own.
        NSString *bundled = TSBundledThemePath(name);
        if ([NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL] || bundled)
            TSLibraryRepairFile(path, bundled, TSLibraryThemeCheck());
    }
    // The macros of the other engines have no copy inside TeXShop: a damaged one goes to the backups, and the LaTeX
    // macros are used.
    for (NSString *name in @[@"Macros_Tex", @"Macros_Bibtex", @"Macros_Index", @"Macros_Metapost"]) {
        NSString *path = [[TSLibraryFolder stringByAppendingPathComponent:[[@"Macros" stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"plist"]] stringByExpandingTildeInPath];
        if ([NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL]) TSLibraryRepairFile(path, nil, TSLibraryMacrosCheck());
    }
    Repair(@"SpellCheck/SpellingExclusions.txt", TSLibraryUTF8TextCheck());
    Repair(@"HTML/Help.html", TSLibraryNonEmptyCheck());
}
