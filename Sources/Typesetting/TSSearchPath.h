// The PATH given to the programs TeXShop starts, and how a program is looked for in it.
// Foundation only: the tests compile this file on its own.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// "~" and "~/..." are expanded with the given home folder; "~user" and "~user/..." are resolved by the
// system. A path that cannot be resolved is returned unchanged.
NSString *TSExpandTildeWithHome(NSString *path, NSString *home);

// The order of the files in /etc/paths.d: numbers compared as numbers; names that compare the same that way
// ("02-x" and "2-x") are ordered literally.
NSComparisonResult TSPathsFileNameCompare(NSString *first, NSString *second);

// The folders listed in a paths file, then in each file of a paths.d folder: trimmed, "~" expanded with home,
// absolute ones only, standardized, each once. Missing files are skipped. The files are read on every call.
NSArray<NSString *> *TSSystemPathFolders(NSString *pathsFile, NSString *pathsDirectory, NSString *home);

// The same for /etc/paths and /etc/paths.d of this Mac, with the user's home folder.
NSArray<NSString *> *TSSystemPathFoldersOfThisMac(void);

// The places searched after the folders of Settings: package managers, then the folders of /etc/paths
// and /etc/paths.d.
NSArray<NSString *> *TSFallbackSearchFolders(NSArray<NSString *> *systemFolders);

// A part of a PATH: an inherited PATH (split at ':', empty elements dropped, nil = the system default),
// or folders added one by one (empty ones, and ones containing ':', are left out).
@interface TSPathSegment : NSObject
+ (instancetype)inheritedPath:(nullable NSString *)path;
+ (instancetype)folder:(nullable NSString *)folder;
+ (instancetype)folders:(NSArray<NSString *> *)folders;
@property (nonatomic, readonly, copy) NSArray<NSString *> *elements;
@end

// The segments joined with ':' in their order; a repeated element is kept only the first time.
NSString *TSComposeSearchPath(NSArray<TSPathSegment *> *segments);

// YES when the file at path, after following links, is a regular file this process can execute.
BOOL TSIsRunnableFile(NSString *path);

// The first runnable file named name in the folders, skipping empty folders, and relative ones when
// absoluteOnly. nil when there is none.
NSString *_Nullable TSFindProgram(NSString *name, NSArray<NSString *> *folders, BOOL absoluteOnly);

// The folders of a PATH string, in order (empty elements dropped).
NSArray<NSString *> *TSSearchPathFolders(NSString *_Nullable path);

NS_ASSUME_NONNULL_END
