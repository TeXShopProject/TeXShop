// SPDX-License-Identifier: GPL-2.0-or-later
// The PDFs of the Help menu open from copies in ~/Library/Caches/<bundle identifier>/Help, so that moving one out of its
// window with the icon in the title bar leaves the PDF inside TeXShop where it is (#130). Each PDF has one copy, at the
// path it has in the Resources folder of TeXShop; the copy stays, and is made again when it is missing or differs.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Where the copy of a PDF in the Resources folder of TeXShop is, or would be; nil for any other file.
FOUNDATION_EXPORT NSURL *_Nullable TSHelpPlaceOfCopy(NSString *path);
/// The copy of a PDF in the Resources folder of TeXShop, made or brought up to date first; nil when it cannot be, and for
/// any other file.
FOUNDATION_EXPORT NSURL *_Nullable TSHelpCopyOfFile(NSString *path);
/// The file to open for a window kept at the last quit: the copy of a PDF inside TeXShop, and a copy made again when it is
/// missing or from another version; without room for a copy, the PDF inside TeXShop. Any other file is returned as it is.
FOUNDATION_EXPORT NSURL *TSHelpURLToRestore(NSURL *url);
/// Whether a file, there or not, is inside TeXShop or among the copies: nothing of the user's is saved there.
FOUNDATION_EXPORT BOOL TSHelpHoldsURL(NSURL *_Nullable url);

NS_ASSUME_NONNULL_END
