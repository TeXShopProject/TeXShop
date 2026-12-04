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

// The non-empty string of the Info.plist key of bundle, or nil.
static NSString *_Nullable TSInfoString(NSBundle *bundle, NSString *key)
{
    id value = [bundle objectForInfoDictionaryKey:key];
    if (value == nil)
        return nil;
    if (![value isKindOfClass:NSString.class])
        return nil;
    NSString *string = value;  // Swift: value as? String
    if (string.length == 0)
        return nil;
    return string;
}

+ (nullable NSString *)helpBookName
{
    return TSInfoString(NSBundle.mainBundle, @"CFBundleHelpBookName");
}

+ (nullable NSString *)helpBookIdentifierForBundle:(NSBundle *)bundle
{
    NSString *name = TSInfoString(bundle, @"CFBundleHelpBookName");
    if (name == nil)
        return nil;
    NSString *version = TSInfoString(bundle, @"CFBundleShortVersionString");
    if (version == nil)
        return name;
    return [NSString stringWithFormat:@"%@*%@", name, version];
}

// Opens anchor in the help book of the main bundle; without a book name nothing is opened, since a
// nil book would look in every help book on the Mac.
static void TSOpenAnchorInBook(NSString *anchor)
{
    NSString *book = [TSHelpAnchor helpBookIdentifierForBundle:NSBundle.mainBundle];
    if (book == nil)
        return;
    [NSHelpManager.sharedHelpManager openHelpAnchor:anchor inBook:book];
}

// When the books of the main bundle were registered; nil until a registration succeeds.
static NSDate *_Nullable TSHelpBooksRegistered;
// How long helpd may take to copy and index the books of a version it has not seen: from no time
// to more than 1.5 seconds on macOS 14 to 26. The application registers them when it has finished
// launching, so this matters only for a section asked for within this time.
static const NSTimeInterval TSHelpBookRegistrationTime = 3;

+ (void)registerHelpBooks
{
    if (TSHelpBooksRegistered != nil)
        return;
    if (![NSHelpManager.sharedHelpManager registerBooksInBundle:NSBundle.mainBundle])
        return;
    TSHelpBooksRegistered = [NSDate date];
}

// The section asked for last while helpd still has time for the books; nil when none waits.
// Only this one is opened when that time is over: a later request replaces it.
static NSString *_Nullable TSWaitingHelpAnchor;

+ (void)openAnchor:(NSString *)anchor
{
    [self registerHelpBooks];
    NSDate *registered = TSHelpBooksRegistered;
    NSTimeInterval wait = 0;
    if (registered != nil)
        wait = TSHelpBookRegistrationTime + registered.timeIntervalSinceNow;
    if (wait <= 0) {
        TSWaitingHelpAnchor = nil;
        TSOpenAnchorInBook(anchor);
        return;
    }
    BOOL alreadyWaiting = TSWaitingHelpAnchor != nil;
    TSWaitingHelpAnchor = [anchor copy];
    if (alreadyWaiting)
        return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *waiting = TSWaitingHelpAnchor;
        TSWaitingHelpAnchor = nil;
        if (waiting == nil)
            return;
        TSOpenAnchorInBook(waiting);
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
    if (anchor == nil || anchor.length == 0)
        return NO;
    [TSHelpAnchor openAnchor:anchor];
    return YES;
}

@end
