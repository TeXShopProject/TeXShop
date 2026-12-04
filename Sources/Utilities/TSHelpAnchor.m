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

+ (void)openAnchor:(NSString *)anchor
{
    NSHelpManager *manager = NSHelpManager.sharedHelpManager;
    NSBundle *bundle = NSBundle.mainBundle;
    // Until the books of this version are registered, helpd does not know the identifier.
    [manager registerBooksInBundle:bundle];
    [manager openHelpAnchor:anchor inBook:[self helpBookIdentifierForBundle:bundle]];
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
