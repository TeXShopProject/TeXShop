// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
// Opens a section of TeXShop's own help book. An NSAlert without a delegate opens its
// help anchor with -[NSHelpManager openHelpAnchor:inBook:] and a nil book, which searches
// every help book on the Mac and may show the Mac User Guide instead; alerts that show a
// help button therefore use the shared instance as their delegate.
@interface TSHelpAnchor : NSObject <NSAlertDelegate>
+ (instancetype)sharedInstance;
// CFBundleHelpBookName of the main bundle.
+ (nullable NSString *)helpBookName;
// Opens anchor in TeXShop's help book.
+ (void)openAnchor:(NSString *)anchor;
// Shows the help button of alert; clicking it opens anchor in TeXShop's help book.
// Replaces the alert's delegate.
+ (void)showHelpButtonInAlert:(NSAlert *)alert anchor:(NSString *)anchor;
@end
NS_ASSUME_NONNULL_END
