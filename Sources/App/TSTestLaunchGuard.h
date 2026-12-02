// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
#include <os/log.h>
#include <pwd.h>
#include <unistd.h>

// A copy of TeXShop that keeps the bundle identifier "TeXShop" shares its settings with the TeXShop
// people use every day: cfprefsd keeps them in ~/Library/Preferences/TeXShop.plist whatever HOME or
// CFFIXED_USER_HOME says. Started for a test (a temporary home, or a library inserted with
// DYLD_INSERT_LIBRARIES), such a copy finds none of the user's files there and writes its own
// settings over the user's. It stops at once instead, before any setting is read. A copy for a test
// needs a bundle identifier of its own.
//
// Libraries that Xcode inserts while debugging (from inside an Xcode application or /usr/lib) do
// not count, so TeXShop can still be run from Xcode.

static inline BOOL TSTestLaunchGuardLibraryIsXcodes(NSString *path)
{
    if ([path hasPrefix:@"/usr/lib/"] || [path hasPrefix:@"/Library/Developer/"])
        return YES;
    for (NSString *part in path.pathComponents)
        if ([part hasPrefix:@"Xcode"] && [part.pathExtension isEqualToString:@"app"])
            return YES;
    return NO;
}

// The reason the launch is stopped, or nil. `environment` is the process environment and `realHome`
// the home folder of the user account.
static inline NSString *TSTestLaunchGuardReason(NSString *bundleIdentifier, NSDictionary<NSString *, NSString *> *environment,
                                               NSString *realHome)
{
    if (![bundleIdentifier isEqualToString:@"TeXShop"])
        return nil;
    NSString *fixedHome = environment[@"CFFIXED_USER_HOME"];
    if (fixedHome.length)
        return [NSString stringWithFormat:@"CFFIXED_USER_HOME is %@", fixedHome];
    NSString *home = environment[@"HOME"];
    if (home.length && realHome.length
        && ![home.stringByStandardizingPath.stringByResolvingSymlinksInPath
               isEqualToString:realHome.stringByStandardizingPath.stringByResolvingSymlinksInPath])
        return [NSString stringWithFormat:@"HOME is %@, not %@", home, realHome];
    for (NSString *library in [environment[@"DYLD_INSERT_LIBRARIES"] componentsSeparatedByString:@":"])
        if (library.length && !TSTestLaunchGuardLibraryIsXcodes(library))
            return [NSString stringWithFormat:@"DYLD_INSERT_LIBRARIES has %@", library];
    return nil;
}

static inline void TSTestLaunchGuard(void)
{
    @autoreleasepool {
        const struct passwd *account = getpwuid(getuid());
        NSString *realHome = account && account->pw_dir ? @(account->pw_dir) : nil;
        NSString *reason = TSTestLaunchGuardReason(NSBundle.mainBundle.bundleIdentifier,
                                                   NSProcessInfo.processInfo.environment, realHome);
        if (reason) {
            // No window or alert: only a test starts TeXShop this way, and it reads the message here or in
            // the log (Console), where it also stays when the copy was opened from the Finder.
            fprintf(stderr, "TeXShop: not started, so that the settings in ~/Library/Preferences/TeXShop.plist "
                            "stay as they are (%s). Give a copy for tests a bundle identifier of its own.\n", reason.UTF8String);
            os_log_error(OS_LOG_DEFAULT, "TeXShop: not started, so that the settings in ~/Library/Preferences/TeXShop.plist "
                         "stay as they are (%{public}s). Give a copy for tests a bundle identifier of its own.", reason.UTF8String);
            exit(78);
        }
    }
}
