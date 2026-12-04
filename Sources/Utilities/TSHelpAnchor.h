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
// the anchor. helpd knows the identifier only once the books of this version are registered, which
// takes it a moment after the first launch of an update; the application registers them when it has
// finished launching, and an anchor asked for before that waits for the registration.
@interface TSHelpAnchor : NSObject <NSAlertDelegate>
+ (instancetype)sharedInstance;
// CFBundleHelpBookName of the main bundle.
+ (nullable NSString *)helpBookName;
// helpd's identifier of the help book of bundle: "<CFBundleHelpBookName>*<CFBundleShortVersionString>",
// or the book name alone when the bundle has no version.
+ (nullable NSString *)helpBookIdentifierForBundle:(NSBundle *)bundle;
// Registers the help books of the main bundle with helpd, until a registration succeeds.
+ (void)registerHelpBooks;
// Opens anchor in TeXShop's help book: at once when the books have been registered for a while,
// otherwise after registering them and giving helpd that while. A section asked for while it waits
// takes the place of the one asked for before, so that only the last one opens.
+ (void)openAnchor:(NSString *)anchor;
// Shows the help button of alert; clicking it opens anchor in TeXShop's help book.
// Replaces the alert's delegate.
+ (void)showHelpButtonInAlert:(NSAlert *)alert anchor:(NSString *)anchor;
@end
NS_ASSUME_NONNULL_END
