// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSHelpAnchor.h"

@implementation TSHelpAnchor

+ (instancetype)sharedInstance
{
    static TSHelpAnchor *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[TSHelpAnchor alloc] init]; });
    return shared;
}

+ (NSString *)helpBookName
{
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleHelpBookName"];
}

+ (NSString *)helpBookIdentifierForBundle:(NSBundle *)bundle
{
    NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleHelpBookName"];
    NSString *version = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (name.length == 0)
        return nil;
    if (![version isKindOfClass:NSString.class] || version.length == 0)
        return name;
    return [NSString stringWithFormat:@"%@*%@", name, version];
}

// When the books of the main bundle were registered; nil until a registration succeeds.
static NSDate *TSHelpBooksRegistered;
// How long helpd may take to copy and index the books of a version it has not seen: from no time
// to more than 1.5 seconds on macOS 14 to 26. The application registers them when it has finished
// launching, so this matters only for a section asked for within this time.
static const NSTimeInterval TSHelpBookRegistrationTime = 3;

+ (void)registerHelpBooks
{
    if (TSHelpBooksRegistered == nil && [NSHelpManager.sharedHelpManager registerBooksInBundle:NSBundle.mainBundle])
        TSHelpBooksRegistered = [NSDate date];
}

// The section asked for last while helpd still has time for the books; nil when none waits.
// Only this one is opened when that time is over: a later request replaces it.
static NSString *TSWaitingHelpAnchor;

+ (void)openAnchor:(NSString *)anchor
{
    [self registerHelpBooks];
    NSTimeInterval wait = TSHelpBooksRegistered ? TSHelpBookRegistrationTime + TSHelpBooksRegistered.timeIntervalSinceNow : 0;
    if (wait <= 0) {
        TSWaitingHelpAnchor = nil;
        [NSHelpManager.sharedHelpManager openHelpAnchor:anchor inBook:[self helpBookIdentifierForBundle:NSBundle.mainBundle]];
        return;
    }
    BOOL alreadyWaiting = TSWaitingHelpAnchor != nil;
    TSWaitingHelpAnchor = [anchor copy];
    if (alreadyWaiting)
        return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *waiting = TSWaitingHelpAnchor;
        TSWaitingHelpAnchor = nil;
        if (waiting != nil)
            [NSHelpManager.sharedHelpManager openHelpAnchor:waiting inBook:[TSHelpAnchor helpBookIdentifierForBundle:NSBundle.mainBundle]];
    });
}

+ (void)showHelpButtonInAlert:(NSAlert *)alert anchor:(NSString *)anchor
{
    alert.showsHelp = YES;
    alert.helpAnchor = anchor;
    // NSAlert does not retain its delegate; the shared instance lives as long as the app.
    alert.delegate = [self sharedInstance];
}

- (BOOL)alertShowHelp:(NSAlert *)alert
{
    NSString *anchor = alert.helpAnchor;
    if (anchor.length == 0)
        return NO;
    [TSHelpAnchor openAnchor:anchor];
    return YES;
}

@end
