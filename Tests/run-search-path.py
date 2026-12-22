#!/usr/bin/env python3
"""The PATH given to the programs TeXShop starts, the external editors, and the queue of alerts.

Compiles Sources/Typesetting/TSSearchPath.m, Sources/Preview/TSExternalEditor.m and Sources/App/TSAlertQueue.m
with a probe that works in its own temporary folder (fake paths files, fake home, fake programs), so that what
is installed on this Mac does not change the result. Checks the order used at each place in the sources.
No window, panel or alert is shown.
Run with a mutation name as the argument to check that the probe notices it; --mutations runs them all.
"""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]

MUTATIONS = {
    'numeric-order-only': ('Sources/Typesetting/TSSearchPath.m', '    if (result == NSOrderedSame)\n        result = [first compare:second options:NSLiteralSearch];\n', ''),
    'relative-lines-kept': ('Sources/Typesetting/TSSearchPath.m', '            if ([folder hasPrefix:@"/"])\n                [folders addObject:folder.stringByStandardizingPath];',
                            '            [folders addObject:folder.stringByStandardizingPath];'),
    'tilde-by-system': ('Sources/Typesetting/TSSearchPath.m', '    if ([path characterAtIndex:1] == \'/\')\n        return [home stringByAppendingPathComponent:[path substringFromIndex:2]];\n', ''),
    'no-dedup': ('Sources/Typesetting/TSSearchPath.m', '    NSMutableOrderedSet<NSString *> *elements = [NSMutableOrderedSet orderedSet];\n    for (TSPathSegment *segment in segments)\n        [elements addObjectsFromArray:segment.elements];\n    return [elements.array componentsJoinedByString:@":"];',
                 '    NSMutableArray<NSString *> *elements = [NSMutableArray array];\n    for (TSPathSegment *segment in segments)\n        [elements addObjectsFromArray:segment.elements];\n    return [elements componentsJoinedByString:@":"];'),
    'colon-folder-kept': ('Sources/Typesetting/TSSearchPath.m', "if ((folder.length > 0) && ![folder containsString:@\":\"])", 'if (folder.length > 0)'),
    'directory-is-program': ('Sources/Typesetting/TSSearchPath.m', 'return S_ISREG(info.st_mode) && (access(file, X_OK) == 0);', 'return access(file, X_OK) == 0;'),
    'no-homebrew': ('Sources/Typesetting/TSSearchPath.m', '@[@"/opt/homebrew/bin", @"/opt/local/bin"]', '@[@"/opt/local/bin"]'),
    'othereditor-path-first': ('Sources/Preview/TSExternalEditor.m', '    if (kind == TSExternalEditorOther)\n        [folders addObject:[home stringByAppendingPathComponent:@"Library/TeXShop/bin"]];\n    [folders addObjectsFromArray:TSSearchPathFolders(path)];',
                               '    [folders addObjectsFromArray:TSSearchPathFolders(path)];\n    if (kind == TSExternalEditorOther)\n        [folders addObject:[home stringByAppendingPathComponent:@"Library/TeXShop/bin"]];'),
    'long-resolved-kept': ('Sources/Typesetting/TSSearchPath.m', '                    if (strlen(full.fileSystemRepresentation) < PATH_MAX)', '                    if (YES)'),
    'relative-result-kept': ('Sources/Typesetting/TSSearchPath.m', '            if (![candidate hasPrefix:@"/"]) {', '            if (NO) {'),
    'previous-task-mixed': ('Sources/Preview/MyPDFKitView-TextMate.m', 'NSTask *previous = (kind == TSExternalEditorTextMate) ? textMateTask : otherEditorTask;',
                            'NSTask *previous = (kind == TSExternalEditorTextMate) ? otherEditorTask : textMateTask;'),
    'relative-result-resolved': ('Sources/Typesetting/TSSearchPath.m', '                candidate = [relative stringByAppendingPathComponent:name];',
                                 '                candidate = [[NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:candidate] stringByStandardizingPath];'),
    'relative-result-joined': ('Sources/Typesetting/TSSearchPath.m', '                candidate = [relative stringByAppendingPathComponent:name];',
                               '                candidate = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:candidate];'),
    'editor-relative': ('Sources/Preview/TSExternalEditor.m', 'return TSFindProgram(name, folders, YES);', 'return TSFindProgram(name, folders, NO);'),
    'group-not-dropped': ('Sources/App/TSAlertQueue.m', '    if ((group != nil) && [self hasAlertInGroup:group])\n        return NO;\n', ''),
    'modal-ignored': ('Sources/App/TSAlertQueue.m', '    if (self.otherModalIsShown()) {', '    if (NO) {'),
    'setting-first-folder': ('Sources/Typesetting/TSSearchPath.m', '    for (NSString *folder in folders)\n        if (TSIsRunnableFile([folder stringByAppendingPathComponent:name]))\n            return folder;\n', ''),
    'setting-unsplit': ('Sources/Typesetting/TSSearchPath.m', '[value ?: @"" componentsSeparatedByString:@":"]', '@[value ?: @""]'),
    'setting-relative-kept': ('Sources/Typesetting/TSSearchPath.m', '        if ([folder hasPrefix:@"/"])\n            [folders addObject:folder.stringByStandardizingPath];\n    }\n    return folders.array;\n}\n\nstatic',
                              '        if (folder.length > 0)\n            [folders addObject:folder.stringByStandardizingPath];\n    }\n    return folders.array;\n}\n\nstatic'),
    'shell-unquoted': ('Sources/Typesetting/TSSearchPath.m', '@"PATH=\'%@\':$PATH; "', '@"PATH=%@:$PATH; "'),
    'tasks-unsplit': ('Sources/Typesetting/TSDocument-Jobs.m', '[TSPathSegment folders:TSTeXFolders()], [TSPathSegment folders:TSGhostscriptFolders()]',
                      '[TSPathSegment folder:[SUD stringForKey:TetexBinPath]], [TSPathSegment folders:TSGhostscriptFolders()]'),
    'starttask-concatenated': ('Sources/Typesetting/TSDocument-Jobs.m', 'filename = TSProgramInFolders(TSTeXFolders(), leafname);',
                               'filename = [[[[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath] stringByAppendingString:@"/"] stringByAppendingString:leafname];'),
    'editor-old-path': ('Sources/Preview/MyPDFKitView-TextMate.m', 'NSString *program = TSExternalEditorProgram(kind, NSHomeDirectory(), [environment objectForKey:@"PATH"]);',
                        'NSString *program = (kind == TSExternalEditorTextMate) ? @"/usr/local/bin/mate" : @"/usr/local/bin/othereditor";'),
}

# The sending code of the preview, run with stand-ins for the view and the document: slow mate and
# othereditor programs show which earlier program each send asks to end.
EDITOR_STUBS = {
    'MyPDFKitView.h': r'''
#import <Cocoa/Cocoa.h>
@class TSDocument;
@interface MyPDFKitView : NSView {
@public
    NSTask *textMateTask;
    NSTask *otherEditorTask;
}
@property (weak) TSDocument *myDocument;
@end
@interface MyPDFKitView (TextMate)
- (void)sendLineToTextMate:(NSInteger)aLine forPath:(NSString *)aPath;
- (void)sendLineToOtherEditor:(NSInteger)aLine forPath:(NSString *)aPath;
@end
''',
    'TSDocument.h': r'''
#import <Cocoa/Cocoa.h>
@interface TSDocument : NSObject
@property (copy) NSDictionary *environment;
- (NSDictionary *)environmentForSubTask;
@end
''',
}

EDITOR_PROBE = r'''
#import "MyPDFKitView.h"
#import "TSDocument.h"
#import "TSAlertQueue.h"
#include <sys/stat.h>

@implementation MyPDFKitView
@end
@implementation TSDocument
- (NSDictionary *)environmentForSubTask { return self.environment; }
@end

static int failures = 0;
static void check(BOOL ok, NSString *message) {
    if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", message.UTF8String); }
    else printf("PASS: %s\n", message.UTF8String);
}
static BOOL waitUntil(BOOL (^done)(void)) {
    for (int i = 0; i < 300 && !done(); i++)
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return done();
}

int main(int argc, char **argv) { @autoreleasepool {
    NSString *base = [@(argv[1]) stringByStandardizingPath];
    NSString *bin = [base stringByAppendingPathComponent:@"editors"];
    [[NSFileManager defaultManager] createDirectoryAtPath:bin withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in @[@"mate", @"othereditor"]) {
        NSString *path = [bin stringByAppendingPathComponent:name];
        [@"#!/bin/sh\nexec /bin/sleep 30\n" writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        chmod(path.fileSystemRepresentation, 0755);
    }
    NSString *source = [base stringByAppendingPathComponent:@"paper.tex"];
    [@"" writeToFile:source atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    TSDocument *document = [[TSDocument alloc] init];
    NSDictionary *inherited = [[NSProcessInfo processInfo] environment];
    document.environment = @{@"PATH": bin, @"HOME": inherited[@"HOME"] ?: base, @"TMPDIR": inherited[@"TMPDIR"] ?: base};
    // No alert may be shown: the programs are there and start.
    [TSAlertQueue sharedQueue].presenter = ^(NSAlert *alert) { check(NO, [NSString stringWithFormat:@"unexpected alert: %@", alert.messageText]); };
    MyPDFKitView *view = [[MyPDFKitView alloc] initWithFrame:NSZeroRect];
    view.myDocument = document;

    [view sendLineToTextMate:3 forPath:source];
    NSTask *mate1 = view->textMateTask;
    [view sendLineToOtherEditor:4 forPath:source];
    NSTask *other1 = view->otherEditorTask;
    check(mate1.isRunning && other1.isRunning && mate1 != other1, @"mate and othereditor run side by side");
    [view sendLineToTextMate:5 forPath:source];
    NSTask *mate2 = view->textMateTask;
    check(waitUntil(^{ return (BOOL)!mate1.isRunning; }) && mate2.isRunning && mate2 != mate1,
          @"a send to TextMate asks the previous mate of the view to end and starts a new one");
    check(other1.isRunning && view->otherEditorTask == other1, @"the othereditor of the view is left running by a send to TextMate");
    [view sendLineToOtherEditor:6 forPath:source];
    NSTask *other2 = view->otherEditorTask;
    check(waitUntil(^{ return (BOOL)!other1.isRunning; }) && other2.isRunning && mate2.isRunning,
          @"a send to othereditor asks only the previous othereditor to end");
    for (NSTask *task in @[mate1, mate2, other1, other2])
        if (task.isRunning) [task terminate];
    return failures ? 1 : 0;
}}
'''


PROBE = r'''
#import <Cocoa/Cocoa.h>
#import "TSSearchPath.h"
#import "TSExternalEditor.h"
#import "TSAlertQueue.h"
#include <sys/stat.h>

static int failures = 0;
static void check(BOOL ok, NSString *message) {
    if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", message.UTF8String); }
    else printf("PASS: %s\n", message.UTF8String);
}
static NSString *base;
static NSString *P(NSString *relative) { return [base stringByAppendingPathComponent:relative]; }
static void put(NSString *relative, NSString *text, short mode) {
    [[NSFileManager defaultManager] createDirectoryAtPath:[P(relative) stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:P(relative) atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    chmod(P(relative).fileSystemRepresentation, mode);
}
static void folder(NSString *relative) {
    [[NSFileManager defaultManager] createDirectoryAtPath:P(relative) withIntermediateDirectories:YES attributes:nil error:NULL];
}
static NSString *J(NSArray *parts) { return [parts componentsJoinedByString:@":"]; }

int main(int argc, char **argv) { @autoreleasepool {
    base = [@(argv[1]) stringByStandardizingPath];
    NSString *home = P(@"home");
    folder(@"home");

    // S1: /etc/paths and /etc/paths.d of a fake system.
    put(@"etc/paths", @"/usr/local/bin\n  /usr/bin  \n\nrelative/bin\n~/own\n~\n/usr/bin\n~root/x\n~nouser-texshop-test/x\n~nouser-texshop-test\n/a/../b\n", 0644);
    put(@"etc/paths.d/10-x", @"/ten\n", 0644);
    put(@"etc/paths.d/2-x", @"/two\n", 0644);
    put(@"etc/paths.d/02-x", @"/zero-two\n", 0644);
    put(@"etc/paths.d/a", @"/a1\n/a2\n", 0644);
    NSArray *expected = @[@"/usr/local/bin", @"/usr/bin", [home stringByAppendingPathComponent:@"own"], home,
                          [@"~root/x" stringByExpandingTildeInPath], @"/b", @"/zero-two", @"/two", @"/ten", @"/a1", @"/a2"];
    NSArray *folders = TSSystemPathFolders(P(@"etc/paths"), P(@"etc/paths.d"), home);
    check([folders isEqualToArray:expected], [NSString stringWithFormat:@"paths and paths.d: lines trimmed, ~ with the given home, ~root by the system, unknown users and relative lines dropped, standardized, each once, files in numeric then literal order: %@", folders]);
    check(TSPathsFileNameCompare(@"2-x", @"10-x") == NSOrderedAscending && TSPathsFileNameCompare(@"02-x", @"2-x") == NSOrderedAscending
          && TSPathsFileNameCompare(@"2-x", @"02-x") == NSOrderedDescending && TSPathsFileNameCompare(@"a", @"a") == NSOrderedSame,
          @"paths.d names: numbers as numbers, then literal order for 02-x and 2-x");
    check([TSSystemPathFolders(P(@"none"), P(@"none.d"), home) isEqualToArray:@[]], @"missing paths files give no folders");
    put(@"etc/paths.d/2-x", @"/two-changed\n", 0644);
    check([TSSystemPathFolders(P(@"etc/paths"), P(@"etc/paths.d"), home) containsObject:@"/two-changed"], @"the paths files are read again at each call");
    check(![TSFallbackSearchFolders(@[]) containsObject:@"/Library/TeX/texbin"] && ![TSFallbackSearchFolders(@[]) containsObject:@"/sw/bin"]
          && [TSFallbackSearchFolders(@[@"/x"]) isEqualToArray:@[@"/opt/homebrew/bin", @"/opt/local/bin", @"/x"]],
          @"fallback: /opt/homebrew/bin, /opt/local/bin, then the system folders; no TeX installation places");

    // ~ of Settings.
    check([TSExpandTildeWithHome(@"~", home) isEqualToString:home] && [TSExpandTildeWithHome(@"~/x", home) isEqualToString:[home stringByAppendingPathComponent:@"x"]]
          && [TSExpandTildeWithHome(@"~root", home) isEqualToString:[@"~root" stringByExpandingTildeInPath]]
          && [TSExpandTildeWithHome(@"~nouser-texshop-test", home) isEqualToString:@"~nouser-texshop-test"]
          && [TSExpandTildeWithHome(@"/a/~", home) isEqualToString:@"/a/~"] && [TSExpandTildeWithHome(@"", home) isEqualToString:@""],
          @"~ and ~/x with the given home, ~root by the system, unknown users unchanged");

    // S2: the parts of a PATH.
    NSArray *fallback = @[@"/fb1", @"/usr/local/bin"];
    NSString *(^normal)(NSString *, NSString *, NSString *) = ^(NSString *inherited, NSString *tex, NSString *gs) {
        return TSComposeSearchPath(@[[TSPathSegment inheritedPath:inherited], [TSPathSegment folder:tex], [TSPathSegment folder:gs], [TSPathSegment folders:fallback]]);
    };
    check([normal(nil, @"", @"") isEqualToString:@"/usr/bin:/bin:/usr/sbin:/sbin:/fb1:/usr/local/bin"], @"no inherited PATH: the system default, then the fallback");
    check([normal(@"", @"/tex", @"/gs") isEqualToString:@"/tex:/gs:/fb1:/usr/local/bin"], @"an empty inherited PATH adds nothing");
    check([normal(@":/a::rel:/usr/local/bin:", @"/tex", @"/usr/local/bin") isEqualToString:@"/a:rel:/usr/local/bin:/tex:/fb1"],
          @"empty elements dropped, relative ones kept, a folder repeated in later parts kept the first time");
    check([normal(@"/a", @"/te:x", @"/gs") isEqualToString:@"/a:/gs:/fb1:/usr/local/bin"], @"a folder of Settings with ':' is left out");
    NSString *experiment = TSComposeSearchPath(@[[TSPathSegment inheritedPath:@"/a"], [TSPathSegment folder:@"/tex"], [TSPathSegment folder:@"/gs"],
                                                 [TSPathSegment folder:@"/doc"], [TSPathSegment folders:fallback]]);
    check([experiment isEqualToString:@"/a:/tex:/gs:/doc:/fb1:/usr/local/bin"], @"a folder given after the settings comes before the fallback");
    NSString *texdoc = TSComposeSearchPath(@[[TSPathSegment folder:@"/tex"], [TSPathSegment inheritedPath:@"/a:/tex"], [TSPathSegment folders:fallback]]);
    check([texdoc isEqualToString:@"/tex:/a:/fb1:/usr/local/bin"], @"texdoc: the TeX folder first, then the inherited PATH and the fallback");
    check([TSSearchPathFolders(@"::/a:b::") isEqualToArray:@[@"/a", @"b"]] && [TSSearchPathFolders(nil) isEqualToArray:@[]], @"the folders of a PATH string");

    // #119: the TeX and Ghostscript settings may list several folders separated by ':'.
    check([TSSettingFolders(nil, home) isEqualToArray:@[]] && [TSSettingFolders(@"", home) isEqualToArray:@[]] && [TSSettingFolders(@":", home) isEqualToArray:@[]]
          && [TSSettingFolders(@"rel:tools", home) isEqualToArray:@[]], @"setting: no folders for nil, an empty value, ':' alone or only relative folders");
    NSArray *listed = TSSettingFolders(@"::~/a::rel:~/b/:/c/../d:/x y/bin:~/a:", home);
    NSArray *listedExpected = @[[home stringByAppendingPathComponent:@"a"], [home stringByAppendingPathComponent:@"b"], @"/d", @"/x y/bin"];
    check([listed isEqualToArray:listedExpected], [NSString stringWithFormat:@"setting: split at ':', empty and relative ones left out, ~ with the given home, standardized, each once, in order: %@", listed]);
    check([TSSettingFolders(@"~", home) isEqualToArray:@[home]] && [TSSettingFolders(@"/Library/TeX/texbin/", home) isEqualToArray:@[@"/Library/TeX/texbin"]]
          && [TSSettingFolders(@"/Library/TeX/texbin", home) isEqualToArray:@[@"/Library/TeX/texbin"]], @"setting: one folder as before, ~ expanded, the final / dropped");
    put(@"set1/tool", @"#!/bin/sh\n", 0644);
    folder(@"set2/tool");
    put(@"set3/tool", @"#!/bin/sh\n", 0755);
    put(@"set4/tool", @"#!/bin/sh\n", 0755);
    NSArray *settingFolders = @[P(@"set1"), P(@"set2"), P(@"set3"), P(@"set4")];
    check([TSFolderWithProgram(settingFolders, @"tool") isEqualToString:P(@"set3")], @"setting: the first folder where the program can run; a file that cannot run and a folder of that name are passed over");
    check([TSFolderWithProgram(settingFolders, @"none") isEqualToString:P(@"set1")] && [TSFolderWithProgram(@[], @"tool") isEqualToString:@""],
          @"setting: the first folder when none has the program, nothing for no folders");
    check([TSProgramInFolders(settingFolders, @"tool") isEqualToString:P(@"set3/tool")] && [TSProgramInFolders(@[], @"tool") isEqualToString:@"/tool"]
          && [TSProgramInFolders(@[P(@"set1")], @"none") isEqualToString:P(@"set1/none")], @"setting: the program in that folder; \"/\" and the name for no folders, as an empty setting gave");
    check(![TSProgramInFolders(TSSettingFolders([P(@"set3") stringByAppendingString:@"/"], home), @"tool") containsString:@"//"], @"setting: no // after a final /");
    check([TSSettingPathString(@[]) isEqualToString:@""] && [TSSettingPathString(@[@"/a", @"/b"]) isEqualToString:@"/a:/b"], @"setting: the folders joined with ':'");
    check([TSShellPathAssignment(@[]) isEqualToString:@""], @"shell: no PATH assignment for no folders");
    NSString *assignment = TSShellPathAssignment(@[@"/a b", @"/it's"]);
    NSTask *shell = [NSTask new];
    shell.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    shell.arguments = @[@"-c", [assignment stringByAppendingString:@"printf %s \"$PATH\""]];
    shell.environment = @{@"PATH": @"/usr/bin:/bin"};
    NSPipe *shellOut = [NSPipe pipe];
    shell.standardOutput = shellOut;
    [shell launchAndReturnError:NULL];
    NSData *shellData = [shellOut.fileHandleForReading readDataToEndOfFile];
    [shell waitUntilExit];
    NSString *shellPath = [[NSString alloc] initWithData:shellData encoding:NSUTF8StringEncoding];
    check([shellPath isEqualToString:@"/a b:/it's:/usr/bin:/bin"], [NSString stringWithFormat:@"shell: the folders, quoted, in front of the PATH: %@", shellPath]);
    NSString *tasks = TSComposeSearchPath(@[[TSPathSegment inheritedPath:@"/i:/B"], [TSPathSegment folders:@[@"/A", @"/B"]], [TSPathSegment folders:@[@"/G1", @"/G2"]],
                                            [TSPathSegment folders:fallback]]);
    check([tasks isEqualToString:@"/i:/B:/A:/G1:/G2:/fb1:/usr/local/bin"], @"tasks: the inherited PATH, then the TeX folders and the Ghostscript folders in the order written; a folder of the inherited PATH stays there");

    // Looking for a program: only a regular file that can run; directories, broken links and files that
    // cannot run are passed over.
    folder(@"bin1/tool");
    put(@"bin2/tool", @"#!/bin/sh\n", 0644);
    [[NSFileManager defaultManager] createSymbolicLinkAtPath:P(@"bin3/tool") withDestinationPath:P(@"nowhere") error:NULL];
    folder(@"bin3");
    [[NSFileManager defaultManager] createSymbolicLinkAtPath:P(@"bin3/tool") withDestinationPath:P(@"nowhere") error:NULL];
    put(@"bin4/real", @"#!/bin/sh\n", 0755);
    folder(@"bin4");
    [[NSFileManager defaultManager] createSymbolicLinkAtPath:P(@"bin4/tool") withDestinationPath:P(@"bin4/real") error:NULL];
    put(@"bin5/tool", @"#!/bin/sh\n", 0755);
    NSArray *bins = @[@"", P(@"bin1"), P(@"bin2"), P(@"bin3"), P(@"bin4"), P(@"bin5")];
    check([TSFindProgram(@"tool", bins, NO) isEqualToString:P(@"bin4/tool")], @"a folder, a file that cannot run and a broken link are passed over; a link to a program counts");
    check(TSFindProgram(@"tool", @[P(@"bin1"), P(@"bin2")], NO) == nil, @"no program found");
    NSString *cwd = [[NSFileManager defaultManager] currentDirectoryPath];
    [[NSFileManager defaultManager] changeCurrentDirectoryPath:base];
    NSString *here = [[NSFileManager defaultManager] currentDirectoryPath];
    check([TSFindProgram(@"tool", @[@"bin5"], NO) isEqualToString:[here stringByAppendingPathComponent:@"bin5/tool"]]
          && TSFindProgram(@"tool", @[@"bin5"], YES) == nil,
          @"a relative folder is searched only when relative folders are allowed (DVI conversion, as before), and the program found there is given with its full path");
    // link/../tools: ".." is taken after the link, as the check took it, and a program that is a link keeps its name.
    put(@"deep/real-tool", @"#!/bin/sh\nbasename \"$0\" > \"$NAME_FILE\"\n", 0755);
    folder(@"deep/sub");
    folder(@"deep/tools");
    [[NSFileManager defaultManager] createSymbolicLinkAtPath:P(@"deep/tools/tool") withDestinationPath:P(@"deep/real-tool") error:NULL];
    [[NSFileManager defaultManager] createSymbolicLinkAtPath:P(@"link") withDestinationPath:P(@"deep/sub") error:NULL];
    NSString *found = TSFindProgram(@"tool", @[@"link/../tools"], NO);
    struct stat foundInfo, realInfo;
    check([found hasPrefix:@"/"] && [found.lastPathComponent isEqualToString:@"tool"]
          && stat(found.fileSystemRepresentation, &foundInfo) == 0 && stat(P(@"deep/real-tool").fileSystemRepresentation, &realInfo) == 0
          && foundInfo.st_ino == realInfo.st_ino,
          [NSString stringWithFormat:@"a relative folder with a link and \"..\": the full path leads to the program that was checked, under its own name: %@", found]);
    // Started from another folder, as the DVI conversion starts it, the program is called by the name looked for.
    NSString *nameFile = P(@"called-as");
    NSTask *started = [[NSTask alloc] init];
    [started setLaunchPath:found];
    [started setCurrentDirectoryPath:NSTemporaryDirectory()];
    [started setEnvironment:@{@"NAME_FILE": nameFile, @"PATH": @"/usr/bin:/bin"}];
    BOOL ran = NO;
    @try { [started launch]; [started waitUntilExit]; ran = (started.terminationStatus == 0); } @catch (NSException *e) { ran = NO; }
    NSString *calledAs = [[NSString stringWithContentsOfFile:nameFile encoding:NSUTF8StringEncoding error:NULL]
                          stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    check(ran && [calledAs isEqualToString:@"tool"], [NSString stringWithFormat:@"started from another folder, it is called by the name looked for: %@", calledAs]);
    // A short relative folder that is a link to a folder with a very long path: the full path given is short and reaches the program.
    // Its length is counted on the real path of the work folder (/tmp is a link to /private/tmp).
    NSString *realBase = [[NSFileManager defaultManager] currentDirectoryPath];
    NSString *longFolder = [realBase stringByAppendingPathComponent:@"long"];
    while (strlen(longFolder.fileSystemRepresentation) < 1016)
        longFolder = [longFolder stringByAppendingPathComponent:[@"" stringByPaddingToLength:MIN(200, 1017 - strlen(longFolder.fileSystemRepresentation)) withString:@"d" startingAtIndex:0]];
    [[NSFileManager defaultManager] createDirectoryAtPath:longFolder withIntermediateDirectories:YES attributes:nil error:NULL];
    // The program itself is made from inside its folder: its full path is too long to be given.
    [[NSFileManager defaultManager] changeCurrentDirectoryPath:longFolder];
    [@"#!/bin/sh\nbasename \"$0\" > \"$NAME_FILE\"\n" writeToFile:@"longtool" atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    chmod("longtool", 0755);
    [[NSFileManager defaultManager] changeCurrentDirectoryPath:realBase];
    // The link names its folder relatively, so that the system can follow it to the program; only the
    // resolved path is too long.
    [[NSFileManager defaultManager] createSymbolicLinkAtPath:P(@"lk") withDestinationPath:[longFolder substringFromIndex:realBase.length + 1] error:NULL];
    NSString *longFound = TSFindProgram(@"longtool", @[@"lk"], NO);
    // The full path given is the short one, through the link, so that the system can still reach the program
    // by it. (Whether a program whose real path is that long can be started is up to macOS: here it is killed.)
    struct stat longInfo;
    check([longFound hasPrefix:@"/"] && [longFound.lastPathComponent isEqualToString:@"longtool"]
          && strlen(longFound.fileSystemRepresentation) < PATH_MAX && stat(longFound.fileSystemRepresentation, &longInfo) == 0 && S_ISREG(longInfo.st_mode),
          [NSString stringWithFormat:@"a short relative link to a folder whose resolved path with the name is over 1,024 bytes: the full path is the short one through the link, and the program is reached by it: %@", longFound]);
    [[NSFileManager defaultManager] changeCurrentDirectoryPath:cwd];

    // S5/S6: the external editors.
    put(@"path1/mate", @"#!/bin/sh\n", 0755);
    put(@"path1/othereditor", @"#!/bin/sh\n", 0755);
    put(@"usrlocal/othereditor", @"#!/bin/sh\n", 0755);
    NSString *editorPath = J(@[@"relative", P(@"bin1"), P(@"path1"), P(@"usrlocal")]);
    check([TSExternalEditorProgram(TSExternalEditorTextMate, home, editorPath) isEqualToString:P(@"path1/mate")], @"mate is looked for in the PATH");
    check([TSExternalEditorProgram(TSExternalEditorOther, home, editorPath) isEqualToString:P(@"path1/othereditor")], @"othereditor in the PATH without one in ~/Library/TeXShop/bin");
    put(@"home/Library/TeXShop/bin/othereditor", @"#!/bin/sh\n", 0755);
    check([TSExternalEditorProgram(TSExternalEditorOther, home, editorPath) isEqualToString:P(@"home/Library/TeXShop/bin/othereditor")],
          @"~/Library/TeXShop/bin/othereditor comes before the PATH");
    chmod(P(@"home/Library/TeXShop/bin/othereditor").fileSystemRepresentation, 0644);
    check([TSExternalEditorProgram(TSExternalEditorOther, home, J(@[P(@"usrlocal")])) isEqualToString:P(@"usrlocal/othereditor")],
          @"an othereditor in ~/Library/TeXShop/bin that cannot run is passed over (the old place is used)");
    put(@"rel/mate", @"#!/bin/sh\n", 0755);
    [[NSFileManager defaultManager] changeCurrentDirectoryPath:base];
    check(TSExternalEditorProgram(TSExternalEditorTextMate, home, @"rel") == nil, @"relative folders of the PATH are not searched for the editors");
    [[NSFileManager defaultManager] changeCurrentDirectoryPath:cwd];
    check(TSExternalEditorProgram(TSExternalEditorTextMate, home, nil) == nil, @"no PATH, no mate");
    check([TSExternalEditorArguments(TSExternalEditorTextMate, 12, @"/a b/\"日本\".tex") isEqualToArray:@[@"--line", @"12", @"/a b/\"日本\".tex"]]
          && [TSExternalEditorArguments(TSExternalEditorOther, 3, @"/x.tex") isEqualToArray:@[@"3", @"/x.tex"]], @"the arguments as before");

    // Starting the editor: an interpreter that does not exist fails to start; #!/usr/bin/env with a missing
    // program starts (and fails inside, which is not reported).
    put(@"bad/othereditor", @"#!/nonexistent/interpreter\n", 0755);
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:TSExternalEditorProgram(TSExternalEditorOther, P(@"nohome"), P(@"bad"))];
    task.arguments = TSExternalEditorArguments(TSExternalEditorOther, 1, @"/x.tex");
    check(![task launchAndReturnError:NULL], @"an editor script with a missing interpreter cannot be started");
    put(@"env/othereditor", @"#!/usr/bin/env texshop-no-such-program\n", 0755);
    task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:TSExternalEditorProgram(TSExternalEditorOther, P(@"nohome"), P(@"env"))];
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    check([task launchAndReturnError:NULL], @"#!/usr/bin/env with a missing program starts");
    [task waitUntilExit];
    // The arguments and the folder reach the editor as one argument each.
    NSString *record = P(@"record.txt");
    put(@"rec/othereditor", [NSString stringWithFormat:@"#!/bin/sh\npwd > '%@'\nfor a in \"$@\"; do echo \"[$a]\" >> '%@'; done\necho \"$PATH\" >> '%@'\n", record, record, record], 0755);
    folder(@"source folder");
    task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:TSExternalEditorProgram(TSExternalEditorOther, P(@"nohome"), P(@"rec"))];
    task.arguments = TSExternalEditorArguments(TSExternalEditorOther, 7, P(@"source folder/a \"b\" 日本.tex"));
    task.currentDirectoryURL = [NSURL fileURLWithPath:P(@"source folder")];
    task.environment = @{@"PATH": J(@[P(@"rec"), @"/usr/bin:/bin"])};
    [task launchAndReturnError:NULL];
    [task waitUntilExit];
    NSString *recorded = [NSString stringWithContentsOfFile:record encoding:NSUTF8StringEncoding error:NULL];
    NSString *wanted = [NSString stringWithFormat:@"%@\n[7]\n[%@]\n%@\n", [P(@"source folder") stringByResolvingSymlinksInPath],
                        P(@"source folder/a \"b\" 日本.tex"), J(@[P(@"rec"), @"/usr/bin:/bin"])];
    check([[recorded stringByReplacingOccurrencesOfString:@"/private/" withString:@"/"] isEqualToString:[wanted stringByReplacingOccurrencesOfString:@"/private/" withString:@"/"]],
          [NSString stringWithFormat:@"the editor gets the line and the file as one argument each, the folder of the source and the PATH: %@", recorded]);

    // The queue of alerts: one at a time, in order, after another modal window; a second alert of a group
    // while one is shown or waiting is dropped.
    [NSApplication sharedApplication];
    TSAlertQueue *queue = [[TSAlertQueue alloc] init];
    NSMutableArray<NSString *> *shown = [NSMutableArray array];
    __block BOOL otherModal = YES;
    __block BOOL taken = YES;
    queue.otherModalIsShown = ^BOOL { return otherModal; };
    NSAlert *(^alert)(NSString *) = ^(NSString *text) { NSAlert *a = [[NSAlert alloc] init]; a.messageText = text; return a; };
    __weak TSAlertQueue *weakQueue = queue;
    queue.presenter = ^(NSAlert *a) {
        [shown addObject:a.messageText];
        if ([a.messageText isEqualToString:@"tiff 1"]) {
            // While this one is up: a TIFF result and an editor alert come.
            [weakQueue showAlert:alert(@"tiff 2") group:nil];
            taken = [weakQueue showAlert:alert(@"editor 2") group:@"editor"];
            // runModal keeps the main queue running: nothing else is shown until this one is closed.
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
            [shown addObject:@"closed"];
        }
    };
    [queue showAlert:alert(@"tiff 1") group:nil];
    [queue showAlert:alert(@"editor 1") group:@"editor"];
    check(![queue showAlert:alert(@"editor dropped") group:@"editor"] && [queue hasAlertInGroup:@"editor"], @"an editor alert while another one waits is dropped");
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    check(shown.count == 0, @"nothing is shown while another modal window is up");
    otherModal = NO;
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
    check([shown isEqualToArray:@[@"tiff 1", @"closed", @"editor 1", @"tiff 2"]] && !taken,
          [NSString stringWithFormat:@"alerts one after another in the order they came; an editor alert while one waits is dropped: %@", shown]);
    check(![queue hasAlertInGroup:@"editor"] && [queue showAlert:alert(@"editor 3") group:@"editor"], @"after the editor alert is closed, the next one is shown again");
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    check([shown.lastObject isEqualToString:@"editor 3"], @"the later editor alert is shown");
    return failures ? 1 : 0;
}}
'''


def run(mutation=None):
    with tempfile.TemporaryDirectory(prefix='texshop-search-path-') as temp:
        temp = Path(temp)
        sources = {}
        for relative in ('Sources/Typesetting/TSSearchPath.m', 'Sources/Preview/TSExternalEditor.m', 'Sources/App/TSAlertQueue.m'):
            sources[relative] = (ROOT / relative).read_text(encoding='utf-8')
        texts = {relative: (ROOT / relative).read_text(encoding='utf-8', errors='surrogateescape')
                 for relative in ('Sources/Typesetting/TSDocument-Jobs.m', 'Sources/Document/TSDocument-Scrap.m', 'Sources/App/HelpDocuments.m',
                                  'Sources/Preview/MyPDFKitView-TextMate.m', 'Sources/Preview/MyPDFKitView-ExternalEditor.m',
                                  'Sources/Typesetting/TSEnginePathDiscovery.m', 'Sources/Editor/TSTextStatistics.m', 'Sources/Preview/MyPDFKitView.h',
                                  'Sources/Document/TSDocument.m', 'Sources/Document/TSDocument-SpreadCombine.m', 'Sources/Windows/TSTextStatisticsPopover.m',
                                  'Sources/Sync/TSDocument-SyncConTeXt.m', 'Sources/Settings/TSPreferenceLaunch.m', 'Sources/Typesetting/TSGhostscriptCheck.inc',
                                  'Resources/Shellscripts/contextforwardsyncwrap', 'Resources/Shellscripts/contextbackwardsyncwrap',
                                  'Resources/Shellscripts/altpdftex', 'Resources/Shellscripts/altpdflatex',
                                  'Resources/TeXShop/bin/altpdflatexc', 'Resources/TeXShop/bin/csv2latex', 'Resources/TeXShop/bin/pdfselectc')}
        if mutation:
            path, old, new = MUTATIONS[mutation]
            table = sources if path in sources else texts
            assert table[path].count(old) == 1, (mutation, table[path].count(old))
            table[path] = table[path].replace(old, new)
        build = temp / 'build'
        build.mkdir()
        files = []
        for relative, text in sources.items():
            (build / Path(relative).name).write_text(text, encoding='utf-8')
            files.append(str(build / Path(relative).name))
        for header in ('Sources/Typesetting/TSSearchPath.h', 'Sources/Preview/TSExternalEditor.h', 'Sources/App/TSAlertQueue.h'):
            (build / Path(header).name).write_text((ROOT / header).read_text(encoding='utf-8'), encoding='utf-8')
        (build / 'probe.m').write_text(PROBE, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-Wno-unused-function', '-I', str(build), '-framework', 'Cocoa',
                        str(build / 'probe.m'), *files, '-o', str(build / 'probe')], check=True)
        work = temp / 'work'
        work.mkdir()
        environment = dict(os.environ, TMPDIR=str(temp))
        # A fixed home makes Foundation give it for ~user of any user; ~user is to be resolved by the system.
        environment.pop('CFFIXED_USER_HOME', None)
        ok = subprocess.run([str(build / 'probe'), str(work)], env=environment, timeout=120).returncode == 0
        # The sending code of the preview, with stand-ins for the view and the document, in a home of its own so
        # that no othereditor of the user is started.
        editor = temp / 'editor'
        editor.mkdir()
        for name, text in EDITOR_STUBS.items():
            (editor / name).write_text(text, encoding='utf-8')
        (editor / 'MyPDFKitView-TextMate.m').write_text(texts['Sources/Preview/MyPDFKitView-TextMate.m'], encoding='utf-8')
        (editor / 'probe.m').write_text(EDITOR_PROBE, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-Wno-objc-property-no-attribute', '-I', str(editor), '-I', str(build),
                        '-framework', 'Cocoa', str(editor / 'probe.m'), str(editor / 'MyPDFKitView-TextMate.m'),
                        *files, '-o', str(editor / 'probe')], check=True)
        home = temp / 'home'
        home.mkdir()
        sends = temp / 'sends'
        sends.mkdir()
        ok = subprocess.run([str(editor / 'probe'), str(sends)], env=dict(os.environ, TMPDIR=str(temp), HOME=str(home), CFFIXED_USER_HOME=str(home)),
                            timeout=120).returncode == 0 and ok
        ok = check_sources(texts) and ok
        return ok


def check_sources(texts):
    ok = True

    def expect(condition, message):
        nonlocal ok
        print(('PASS: ' if condition else 'FAIL: ') + message)
        ok = ok and condition

    jobs = texts['Sources/Typesetting/TSDocument-Jobs.m']
    method = jobs[jobs.index('- (NSString *)subTaskSearchPath\n'):]
    method = method[:method.index('\n}\n')]
    expect('return TSComposeSearchPath(@[[TSPathSegment inheritedPath:[[[NSProcessInfo processInfo] environment] objectForKey:@"PATH"]],\n'
           '                                 [TSPathSegment folders:TSTeXFolders()], [TSPathSegment folders:TSGhostscriptFolders()],\n'
           '                                 [TSPathSegment folders:TSFallbackSearchFolders(TSSystemPathFoldersOfThisMac())]]);' in method,
           'tasks: the inherited PATH, the TeX and the Ghostscript folders of Settings in the order written, then the fallback (#119)')
    expect('[env setObject: [self subTaskSearchPath] forKey: @"PATH"];' in jobs and 'subTaskSearchPathAddingFolder' not in jobs, 'environmentForSubTask uses it')
    scrap = texts['Sources/Document/TSDocument-Scrap.m']
    expect('[env setObject: [self subTaskSearchPath] forKey: @"PATH"];' in scrap and '[inputs appendString:additionalPath];' in scrap,
           'Experiment: the same PATH as the source window; the folder of the document stays in TEXINPUTS')
    expect('absolutePath = [TSFolderWithProgram(TSTeXFolders(), enginePath) stringByAppendingPathComponent:enginePath];' in scrap, 'Experiment engine: the first TeX folder that has it')
    expect('filename = TSProgramInFolders(TSTeXFolders(), leafname);' in jobs, 'typesetting: the first TeX folder that has the program')
    expect('bibProgramPath = TSProgramInFolders(TSTeXFolders(), bibtexEngineString);' in jobs, 'BibTeX: checked in the first TeX folder that has it')
    expect('epstopdfPath = TSProgramInFolders(TSTeXFolders(), @"epstopdf");' in jobs, 'EPS: epstopdf of the first TeX folder that has it')
    expect(jobs.count('path = TSProgramInFolders(TSTeXFolders(), @"simpdftex");') == 2, 'altpdftex to simpdftex: simpdftex in the TeX folders')
    expect('--tex-path' not in jobs and jobs.count('myEngine = [enginePath stringByAppendingString:@" --maxpfb"];') == 2,
           'continuous TeX and Ghostscript: no --tex-path, the scripts find TeX and dvips in the PATH')
    for name in ('altpdftex', 'altpdflatex'):
        script = texts['Resources/Shellscripts/' + name]
        expect('${texpath}' not in script and '\n\t\t"${texprogram}" ' in script and '\t"${dvips}" -R' in script and 'distillerpath=""\n' in script
               and '[--tex-path dir]' not in script, name + ': TeX and dvips by name, no default distiller folder, --tex-path not offered')
    check = texts['Sources/Typesetting/TSGhostscriptCheck.inc']
    expect('distillerPath = simpdftex ? @"/usr/local/bin" : @""' in check, 'the Ghostscript check: /usr/local/bin by default only for simpdftex')
    help = texts['Sources/App/HelpDocuments.m']
    expect('binPath = TSFolderWithProgram(TSTeXFolders(), @"texdoc");' in help and '[TSPathSegment folders:TSTeXFolders()], [TSPathSegment inheritedPath:' in help,
           'texdoc: the first TeX folder that has it; the TeX folders first in its PATH')
    document = texts['Sources/Document/TSDocument.m']
    for name, text in (('HelpDocuments', help), ('TSDocument', document)):
        expect('TSShellPathAssignment(TSTeXFolders()), kpsetool, target' in text and 'PATH=%@:$PATH' not in text, name + ': kpsewhich with the TeX folders quoted in front of the PATH')
    expect('for (NSString *texFolder in TSTeXFolders())' in texts['Sources/Document/TSDocument-SpreadCombine.m'], 'Combine Spreads: pdftex of the first TeX folder that has it')
    expect('detexInFolder:TSFolderWithProgram(TSSettingFolders([NSUserDefaults.standardUserDefaults stringForKey:@"TetexBinPath"], NSHomeDirectory()), @"detex")' in texts['Sources/Windows/TSTextStatisticsPopover.m'], 'Text Statistics: detex of the first TeX folder that has it')
    sync = texts['Sources/Sync/TSDocument-SyncConTeXt.m']
    expect('TSFolderWithProgram(folders, @"mtxrun")' in sync and sync.count('[self conTeXtSyncFolderWithEnvironment:&syncEnvironment]') == 2
           and '[self.myDocument conTeXtSyncFolderWithEnvironment:&syncEnvironment]' in texts['Sources/Preview/MyPDFKitView-ExternalEditor.m'],
           'ConTeXt sync: mtxrun of the first TeX folder that has it, in all three places')
    for name in ('contextforwardsyncwrap', 'contextbackwardsyncwrap'):
        expect('setenv PATH' not in texts['Resources/Shellscripts/' + name], name + ': the PATH of TeXShop as it is')
    for name in ('altpdflatexc', 'csv2latex', 'pdfselectc'):
        expect('setting_folders() {' in texts['Resources/TeXShop/bin/' + name], name + ': the setting split into folders')
    expect('![binPath containsString:@":"]' in texts['Sources/Settings/TSPreferenceLaunch.m'], '/usr/texbin is replaced only in a value of one folder')
    conversion = jobs[jobs.index('- (NSString *)conversionProgramNamed:(NSString *)name inPath:(NSString *)path'):]
    conversion = conversion[:conversion.index('\n}\n')]
    expect('((usedProgram == nil) && (! [[NSFileManager defaultManager] fileExistsAtPath: enginePath]))' in jobs,
           'a converter found by name is started even if it has gone since, so that the failure is reported')
    expect('[TSTeXFolders() arrayByAddingObjectsFromArray:TSSearchPathFolders(path)]' in conversion and 'TSFindProgram(name, folders, NO)' in conversion,
           'dvips and dvipdfmx: the TeX folders of Settings, then the PATH of the conversion (relative folders of the PATH as before)')
    expect('"Program used: %@"' in jobs and 'usedProgram = dvips;' in jobs and 'usedProgram = dvipdfmx;' in jobs, 'a failed DVI conversion names the converter it used')
    discovery = texts['Sources/Typesetting/TSEnginePathDiscovery.m']
    expect('for (NSString *path in TSSystemPathFoldersOfThisMac()) add(path);' in discovery and '"/etc/paths.d"' not in discovery,
           'Detect Paths reads /etc/paths and /etc/paths.d with the same function')
    editor = texts['Sources/Preview/MyPDFKitView-TextMate.m']
    expect('/usr/local/bin' not in editor and 'TSExternalEditorProgram(kind, NSHomeDirectory(), [environment objectForKey:@"PATH"])' in editor
           and 'task.environment = environment;' in editor, 'the editors are looked for and started with the PATH of the tasks')
    terminate = editor.index('[previous terminate]')
    expect(terminate < editor.index('TSExternalEditorProgram(kind') and 'waitUntilExit' not in editor,
           'the previous program of the same view and editor is asked to end before looking, without waiting')
    expect(editor.count('showAlert:alert group:TSExternalEditorAlertGroup') == 2, 'not found and not started: an alert, one at a time for the application')
    external = texts['Sources/Preview/MyPDFKitView-ExternalEditor.m']
    expect('synctex' not in external.split('- (void)allocateExternalSyncScanner')[0] and 'externalSyncTask' not in external
           and 'externalSyncTask' not in texts['Sources/Preview/MyPDFKitView.h'], 'the unreachable synctex -x code is gone')
    statistics = texts['Sources/Editor/TSTextStatistics.m']
    expect('@"/usr/bin"' not in statistics, 'detex has no /usr/bin fallback')
    return ok


def main():
    if sys.argv[1:] == ['--mutations']:
        missed = []
        for name in MUTATIONS:
            result = subprocess.run([sys.executable, __file__, name], capture_output=True, text=True)
            print(('PASS: detected mutation ' if result.returncode != 0 else 'FAIL: missed mutation ') + name)
            if result.returncode == 0:
                missed.append(name)
        sys.exit(1 if missed else 0)
    ok = run(sys.argv[1] if len(sys.argv) > 1 else None)
    if ok:
        print('PASS: search path, editors and alert queue')
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
