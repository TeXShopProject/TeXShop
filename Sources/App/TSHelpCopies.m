// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSHelpCopies.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>

static NSURL *TSHelpCopiesFolder(void)
{
    NSURL *caches = [NSFileManager.defaultManager URLForDirectory:NSCachesDirectory inDomain:NSUserDomainMask
                                                appropriateForURL:nil create:NO error:NULL];
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier ?: @"TeXShop";
    return [[caches URLByAppendingPathComponent:identifier isDirectory:YES] URLByAppendingPathComponent:@"Help" isDirectory:YES];
}

// The path with every link followed, in the order of the path as the file system does it; nil when nothing is there.
static NSString *_Nullable TSHelpRealPath(NSString *path)
{
    char *real = path.length ? realpath(path.fileSystemRepresentation, NULL) : NULL;
    NSString *result = real ? [NSFileManager.defaultManager stringWithFileSystemRepresentation:real length:strlen(real)] : nil;
    free(real);
    return result;
}

// The path of a file below a folder, empty for the folder itself, nil when it is not in it. Links of the folders are
// followed, and with followsFile also the file when it is a link. Volumes may ignore case, so names that differ only in
// case count as the same.
static NSString *_Nullable TSHelpPathBelow(NSURL *folder, NSString *path, BOOL followsFile)
{
    NSString *root = folder.path;
    if (root == nil)
        return nil;
    NSString *realRoot = TSHelpRealPath(root) ?: root;
    NSString *realFolder = TSHelpRealPath(path.stringByDeletingLastPathComponent);
    NSMutableArray<NSArray<NSString *> *> *pairs = [NSMutableArray arrayWithObject:@[root.stringByStandardizingPath, path.stringByStandardizingPath]];
    if (realFolder)
        [pairs addObject:@[realRoot, [realFolder stringByAppendingPathComponent:path.lastPathComponent]]];
    NSString *realFile = followsFile ? TSHelpRealPath(path) : nil;
    if (realFile)
        [pairs addObject:@[realRoot, realFile]];
    for (NSArray<NSString *> *pair in pairs) {
        NSArray<NSString *> *above = pair[0].pathComponents, *below = pair[1].pathComponents;
        if (below.count < above.count)
            continue;
        NSRange first = NSMakeRange(0, above.count);
        NSString *start = [NSString pathWithComponents:[below subarrayWithRange:first]];
        if ([start compare:[NSString pathWithComponents:above] options:NSCaseInsensitiveSearch] == NSOrderedSame)
            return [NSString pathWithComponents:[below subarrayWithRange:NSMakeRange(above.count, below.count - above.count)]];
    }
    return nil;
}

// Whether a link in the Caches folder stands for one of the folders of a copy, and leads elsewhere.
static BOOL TSHelpLinkLeadsToCopy(NSString *place)
{
    NSUInteger caches = TSHelpCopiesFolder().path.pathComponents.count - 2;
    for (NSString *folder = place.stringByDeletingLastPathComponent; folder.pathComponents.count > caches; folder = folder.stringByDeletingLastPathComponent)
        if ([[NSFileManager.defaultManager attributesOfItemAtPath:folder error:NULL].fileType isEqualToString:NSFileTypeSymbolicLink])
            return YES;
    return NO;
}

NSURL *TSHelpPlaceOfCopy(NSString *path)
{
    NSURL *resources = NSBundle.mainBundle.resourceURL;
    NSString *below = resources ? TSHelpPathBelow(resources, path, NO) : nil;
    return [below.pathExtension.lowercaseString isEqualToString:@"pdf"] ? [TSHelpCopiesFolder() URLByAppendingPathComponent:below isDirectory:NO] : nil;
}

NSURL *TSHelpCopyOfFile(NSString *path)
{
    NSURL *copy = TSHelpPlaceOfCopy(path);
    NSString *place = copy.path;
    if (place == nil || TSHelpLinkLeadsToCopy(place))
        return nil;
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *folder = place.stringByDeletingLastPathComponent;
    if (![files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL])
        return nil;
    // A link in the place of the copy is not followed, and counts as another file.
    if ([files contentsEqualAtPath:path andPath:place])
        return copy;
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
    NSString *below = TSHelpPathBelow(TSHelpCopiesFolder(), path, NO);
    NSString *place = below ? [TSHelpCopiesFolder() URLByAppendingPathComponent:below isDirectory:NO].path : nil;
    // A file that is where such a link leads, readable or not, is not a copy.
    struct stat status;
    BOOL isGone = stat(path.fileSystemRepresentation, &status) != 0 && (errno == ENOENT || errno == ENOTDIR);
    if (place == nil || (!isGone && TSHelpLinkLeadsToCopy(place)))
        below = resources ? TSHelpPathBelow(resources, path, NO) : nil;
    NSURL *bundled = [below.pathExtension.lowercaseString isEqualToString:@"pdf"] ? [resources URLByAppendingPathComponent:below isDirectory:NO] : nil;
    NSString *bundledPath = bundled.path;
    if (bundledPath == nil || ![NSFileManager.defaultManager fileExistsAtPath:bundledPath])
        return url;
    return TSHelpCopyOfFile(bundledPath) ?: bundled;
}

BOOL TSHelpHoldsURL(NSURL *url)
{
    NSString *path = url.isFileURL ? url.path : nil;
    return path != nil && (TSHelpPathBelow(NSBundle.mainBundle.bundleURL, path, YES) != nil || TSHelpPathBelow(TSHelpCopiesFolder(), path, YES) != nil);
}
