// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// TeXShop's document controller (TSDocumentController) opens TeXShop's own text files for editing (the command completion
/// file, the spell checking rules, the file of the LaTeX Panel's buttons): the file a symbolic link points to, and not a copy open for preview only.
@protocol TSOwnTextFileOpening <NSObject>
- (void)openOwnTextFileAtURL:(NSURL *)url completionHandler:(nullable void (^)(NSDocument *_Nullable document))completionHandler;
@end

NS_ASSUME_NONNULL_END
