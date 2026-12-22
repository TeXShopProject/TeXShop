#import "TSSearchPath.h"
#include <sys/stat.h>
#include <limits.h>
#include <stdlib.h>
#include <unistd.h>

static NSString *const TSDefaultInheritedPath = @"/usr/bin:/bin:/usr/sbin:/sbin";

NSString *TSExpandTildeWithHome(NSString *path, NSString *home)
{
    if (![path hasPrefix:@"~"])
        return path;
    if (path.length == 1)
        return home;
    if ([path characterAtIndex:1] == '/')
        return [home stringByAppendingPathComponent:[path substringFromIndex:2]];
    return path.stringByExpandingTildeInPath;
}

NSComparisonResult TSPathsFileNameCompare(NSString *first, NSString *second)
{
    NSComparisonResult result = [first compare:second options:NSNumericSearch];
    if (result == NSOrderedSame)
        result = [first compare:second options:NSLiteralSearch];
    return result;
}

NSArray<NSString *> *TSSystemPathFolders(NSString *pathsFile, NSString *pathsDirectory, NSString *home)
{
    NSMutableArray<NSString *> *files = [NSMutableArray arrayWithObject:pathsFile];
    NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:pathsDirectory error:NULL] ?: @[];
    names = [names sortedArrayUsingComparator:^NSComparisonResult(NSString *first, NSString *second) {
        return TSPathsFileNameCompare(first, second);
    }];
    for (NSString *name in names)
        [files addObject:[pathsDirectory stringByAppendingPathComponent:name]];

    NSMutableOrderedSet<NSString *> *folders = [NSMutableOrderedSet orderedSet];
    for (NSString *file in files) {
        NSString *contents = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL];
        if (contents == nil)
            continue;
        for (NSString *line in [contents componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (trimmed.length == 0)
                continue;
            NSString *folder = TSExpandTildeWithHome(trimmed, home);
            if ([folder hasPrefix:@"/"])
                [folders addObject:folder.stringByStandardizingPath];
        }
    }
    return folders.array;
}

NSArray<NSString *> *TSSystemPathFoldersOfThisMac(void)
{
    return TSSystemPathFolders(@"/etc/paths", @"/etc/paths.d", NSHomeDirectory());
}

NSArray<NSString *> *TSFallbackSearchFolders(NSArray<NSString *> *systemFolders)
{
    return [@[@"/opt/homebrew/bin", @"/opt/local/bin"] arrayByAddingObjectsFromArray:systemFolders];
}

@implementation TSPathSegment

- (instancetype)initWithElements:(NSArray<NSString *> *)elements
{
    if ((self = [super init]))
        _elements = [elements copy];
    return self;
}

+ (instancetype)inheritedPath:(nullable NSString *)path
{
    return [[self alloc] initWithElements:TSSearchPathFolders(path ?: TSDefaultInheritedPath)];
}

+ (instancetype)folder:(nullable NSString *)folder
{
    return [self folders:(folder != nil) ? @[folder] : @[]];
}

+ (instancetype)folders:(NSArray<NSString *> *)folders
{
    NSMutableArray<NSString *> *elements = [NSMutableArray array];
    for (NSString *folder in folders)
        if ((folder.length > 0) && ![folder containsString:@":"])
            [elements addObject:folder];
    return [[self alloc] initWithElements:elements];
}

@end

NSString *TSComposeSearchPath(NSArray<TSPathSegment *> *segments)
{
    NSMutableOrderedSet<NSString *> *elements = [NSMutableOrderedSet orderedSet];
    for (TSPathSegment *segment in segments)
        [elements addObjectsFromArray:segment.elements];
    return [elements.array componentsJoinedByString:@":"];
}

NSArray<NSString *> *TSSearchPathFolders(NSString *_Nullable path)
{
    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    for (NSString *element in [path ?: @"" componentsSeparatedByString:@":"])
        if (element.length > 0)
            [folders addObject:element];
    return folders;
}

BOOL TSIsRunnableFile(NSString *path)
{
    struct stat info;
    const char *file = path.fileSystemRepresentation;
    if ((file == NULL) || (stat(file, &info) != 0))
        return NO;
    return S_ISREG(info.st_mode) && (access(file, X_OK) == 0);
}

NSString *_Nullable TSFindProgram(NSString *name, NSArray<NSString *> *folders, BOOL absoluteOnly)
{
    for (NSString *folder in folders) {
        if ((folder.length == 0) || (absoluteOnly && ![folder hasPrefix:@"/"]))
            continue;
        NSString *candidate = [folder stringByAppendingPathComponent:name];
        if (TSIsRunnableFile(candidate)) {
            // A relative folder was checked from the current folder of TeXShop; the program is run from another
            // folder, so it is given with a full path. The folder is resolved by the system, links and ".." in
            // the order the check followed them, and the name that was looked for is put after it, so that the
            // program is started under its own name even when it is a link.
            // If the resolved path would be too long to start the program by, the folder is kept as it was
            // given, after the current folder.
            if (![candidate hasPrefix:@"/"]) {
                NSString *relative = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:folder];
                char resolved[PATH_MAX];
                if (realpath(relative.fileSystemRepresentation, resolved) != NULL) {
                    NSString *full = [[NSFileManager.defaultManager stringWithFileSystemRepresentation:resolved length:strlen(resolved)]
                                      stringByAppendingPathComponent:name];
                    if (strlen(full.fileSystemRepresentation) < PATH_MAX)
                        relative = [full stringByDeletingLastPathComponent];
                }
                candidate = [relative stringByAppendingPathComponent:name];
            }
            return candidate;
        }
    }
    return nil;
}

NSArray<NSString *> *TSSettingFolders(NSString *_Nullable value, NSString *home)
{
    NSMutableOrderedSet<NSString *> *folders = [NSMutableOrderedSet orderedSet];
    for (NSString *element in [value ?: @"" componentsSeparatedByString:@":"]) {
        NSString *folder = TSExpandTildeWithHome(element, home);
        if ([folder hasPrefix:@"/"])
            [folders addObject:folder.stringByStandardizingPath];
    }
    return folders.array;
}

NSString *TSFolderWithProgram(NSArray<NSString *> *folders, NSString *name)
{
    for (NSString *folder in folders)
        if (TSIsRunnableFile([folder stringByAppendingPathComponent:name]))
            return folder;
    return folders.firstObject ?: @"";
}

NSString *TSProgramInFolders(NSArray<NSString *> *folders, NSString *name)
{
    if (folders.count == 0)
        return [@"/" stringByAppendingString:name];
    return [TSFolderWithProgram(folders, name) stringByAppendingPathComponent:name];
}

NSString *TSSettingPathString(NSArray<NSString *> *folders)
{
    return [folders componentsJoinedByString:@":"];
}

NSString *TSShellPathAssignment(NSArray<NSString *> *folders)
{
    if (folders.count == 0)
        return @"";
    NSString *quoted = [TSSettingPathString(folders) stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
    return [NSString stringWithFormat:@"PATH='%@':$PATH; ", quoted];
}
