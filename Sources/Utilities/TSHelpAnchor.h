// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
// Opens a section of TeXShop's own help book. An NSAlert without a delegate opens its
// help anchor with -[NSHelpManager openHelpAnchor:inBook:] and a nil book, which searches
// every help book on the Mac and may show the Mac User Guide instead; alerts that show a
// help button therefore use the shared instance as their delegate.
//
// The book is named by helpd's identifier, "<CFBundleHelpBookName>*<CFBundleShortVersionString>",
// not by its title alone: every TeXShop (another version, the in-house build) registers a book
// with the same title, and helpd looks an anchor up in one of them only, often a book without
// the anchor. The bundle's books are registered first, so the identifier is known also the first
// time help is asked for after an update.
@interface TSHelpAnchor : NSObject <NSAlertDelegate>
+ (instancetype)sharedInstance;
// CFBundleHelpBookName of the main bundle.
+ (nullable NSString *)helpBookName;
// helpd's identifier of the help book of bundle: "<CFBundleHelpBookName>*<CFBundleShortVersionString>",
// or the book name alone when the bundle has no version.
+ (nullable NSString *)helpBookIdentifierForBundle:(NSBundle *)bundle;
// Opens anchor in TeXShop's help book.
+ (void)openAnchor:(NSString *)anchor;
// Shows the help button of alert; clicking it opens anchor in TeXShop's help book.
// Replaces the alert's delegate.
+ (void)showHelpButtonInAlert:(NSAlert *)alert anchor:(NSString *)anchor;
@end
NS_ASSUME_NONNULL_END
