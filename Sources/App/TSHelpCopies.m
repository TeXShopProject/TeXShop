// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSHelpCopies.h"
#include <stdio.h>

static NSURL *TSHelpCopiesFolder(void)
{
    NSURL *caches = [NSFileManager.defaultManager URLForDirectory:NSCachesDirectory inDomain:NSUserDomainMask
                                                appropriateForURL:nil create:NO error:NULL];
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier ?: @"TeXShop";
    return [[caches URLByAppendingPathComponent:identifier isDirectory:YES] URLByAppendingPathComponent:@"Help" isDirectory:YES];
}

// The path of a file with the links of the folder it is in followed, also when the file itself is not there.
static NSString *TSHelpPathInRealFolder(NSString *path)
{
    NSString *standard = path.stringByStandardizingPath;
    return [standard.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath
            stringByAppendingPathComponent:standard.lastPathComponent];
}

// The path of a file below a folder, nil when it is not in it. Volumes may ignore case, so names that differ only in
// case count as the same.
static NSString *TSHelpPathBelow(NSURL *folder, NSString *path)
{
    NSString *root = folder.path;
    if (root == nil)
        return nil;
    for (NSArray<NSString *> *pair in @[@[root.stringByStandardizingPath, path.stringByStandardizingPath],
                                       @[root.stringByResolvingSymlinksInPath, TSHelpPathInRealFolder(path)],
                                       @[root.stringByResolvingSymlinksInPath, path.stringByResolvingSymlinksInPath]]) {
        NSArray<NSString *> *above = pair[0].pathComponents, *below = pair[1].pathComponents;
        if (below.count <= above.count)
            continue;
        NSRange first = NSMakeRange(0, above.count);
        NSString *start = [NSString pathWithComponents:[below subarrayWithRange:first]];
        if ([start compare:[NSString pathWithComponents:above] options:NSCaseInsensitiveSearch] == NSOrderedSame)
            return [NSString pathWithComponents:[below subarrayWithRange:NSMakeRange(above.count, below.count - above.count)]];
    }
    return nil;
}

NSURL *TSHelpCopyOfFile(NSString *path)
{
    NSURL *resources = NSBundle.mainBundle.resourceURL;
    NSString *below = resources ? TSHelpPathBelow(resources, path) : nil;
    NSURL *copy = below ? [TSHelpCopiesFolder() URLByAppendingPathComponent:below isDirectory:NO] : nil;
    NSString *place = copy.path;
    if (place == nil)
        return nil;
    NSFileManager *files = NSFileManager.defaultManager;
    // A link in the place of the copy is not followed, and counts as another file.
    if ([files contentsEqualAtPath:path andPath:place])
        return copy;
    NSString *folder = place.stringByDeletingLastPathComponent;
    if (![files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL])
        return nil;
    // Made beside its place and then put there, so that an interrupted copy is never opened.
    NSString *made = [folder stringByAppendingPathComponent:[@"." stringByAppendingString:NSUUID.UUID.UUIDString]];
    if ([files copyItemAtPath:path toPath:made error:NULL] &&
        rename(made.fileSystemRepresentation, place.fileSystemRepresentation) == 0)
        return copy;
    [files removeItemAtPath:made error:NULL];
    return nil;
}

NSURL *TSHelpURLToRestore(NSURL *url)
{
    NSString *path = url.path;
    if (!url.isFileURL || path == nil)
        return url;
    NSURL *resources = NSBundle.mainBundle.resourceURL;
    NSString *below = TSHelpPathBelow(TSHelpCopiesFolder(), path);
    NSString *bundled = below ? [resources URLByAppendingPathComponent:below isDirectory:NO].path : path;
    if (bundled == nil || ![NSFileManager.defaultManager fileExistsAtPath:bundled])
        return url;
    return TSHelpCopyOfFile(bundled) ?: url;
}

BOOL TSHelpHoldsURL(NSURL *url)
{
    NSString *path = url.isFileURL ? url.path : nil;
    return path != nil && (TSHelpPathBelow(NSBundle.mainBundle.bundleURL, path) != nil || TSHelpPathBelow(TSHelpCopiesFolder(), path) != nil);
}
