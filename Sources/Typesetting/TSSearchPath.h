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

// The folders of a TeX or Ghostscript setting of Settings > Typesetting > Paths, which may list several folders
// separated by ':' (#119): each one with "~" expanded with home, only those that then begin with '/', standardized,
// each once, in the order written. Empty for nil, an empty value, or a value with no such folder.
NSArray<NSString *> *TSSettingFolders(NSString *_Nullable value, NSString *home);

// The folders of the TeX and of the Ghostscript setting. Macros, so that the settings are read through SUD of the
// file that uses them (globals.h), as the other settings are.
#define TSTeXFolders() TSSettingFolders([SUD stringForKey:TetexBinPath], NSHomeDirectory())
#define TSGhostscriptFolders() TSSettingFolders([SUD stringForKey:GSBinPath], NSHomeDirectory())

// The first of the folders where name is a runnable file; the first folder when none has it, and the empty
// string for no folders.
NSString *TSFolderWithProgram(NSArray<NSString *> *folders, NSString *name);

// The program name in the folders: in the folder TSFolderWithProgram gives, or "/" followed by the name for no
// folders, as the path made from an empty setting has always been.
NSString *TSProgramInFolders(NSArray<NSString *> *folders, NSString *name);

// The folders joined with ':'; the empty string for no folders.
NSString *TSSettingPathString(NSArray<NSString *> *folders);

// A shell command that puts the folders in front of the PATH, quoted, followed by "; "; the empty string for no
// folders, so that no empty element makes the shell look in the current folder.
NSString *TSShellPathAssignment(NSArray<NSString *> *folders);

NS_ASSUME_NONNULL_END
