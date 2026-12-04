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

+ (void)openAnchor:(NSString *)anchor
{
    [NSHelpManager.sharedHelpManager openHelpAnchor:anchor inBook:[self helpBookName]];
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
