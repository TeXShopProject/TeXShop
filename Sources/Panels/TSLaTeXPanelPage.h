// SPDX-License-Identifier: GPL-2.0-or-later
// One page of the LaTeX Panel as a JSON file: the title of its tab and its buttons by their places, for loading a page
// into the user's page and exporting it. The pages TeXShop comes with (LaTeXPanel/Pages) are such files too.
#import <Foundation/Foundation.h>
#import "TSLaTeXPanelButton.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const TSLaTeXPanelPageErrorDomain;
typedef NS_ERROR_ENUM(TSLaTeXPanelPageErrorDomain, TSLaTeXPanelPageError) {
	/// Not a page of the LaTeX Panel, or a damaged one.
	TSLaTeXPanelPageErrorBroken = 1,
	/// A page a newer version of TeXShop exported.
	TSLaTeXPanelPageErrorNewer,
};

@interface TSLaTeXPanelPage : NSObject
- (instancetype)initWithTitle:(NSString *)title buttons:(NSDictionary<NSNumber *, TSLaTeXPanelButton *> *)buttons columns:(NSInteger)columns NS_DESIGNATED_INITIALIZER;
/// Reads a file; every button and shape gets a new identifier of the user's.
- (nullable instancetype)initWithJSONData:(NSData *)data group:(NSString *)group rows:(NSInteger)rows columns:(NSInteger)columns
									error:(NSError *_Nullable *_Nullable)error;
- (instancetype)init NS_UNAVAILABLE;
/// A title as a tab shows it: on one line, with no space around it.
+ (NSString *)titleOnOneLine:(NSString *)title;
/// The title of the tab; empty for none.
@property (readonly, copy) NSString *title;
/// The buttons by the tags of their places.
@property (readonly, copy) NSDictionary<NSNumber *, TSLaTeXPanelButton *> *buttons;
@property (readonly) NSInteger columns;
@property (readonly) NSData *JSONData;
/// The same page with the descriptions translated.
- (TSLaTeXPanelPage *)pageByTranslating:(NSString *(NS_NOESCAPE ^)(NSString *text))translate;
@end

NS_ASSUME_NONNULL_END
