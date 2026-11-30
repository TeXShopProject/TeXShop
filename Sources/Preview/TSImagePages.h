// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

/// The pages of an image file of several images, such as a TIFF of several pages, as a PDF with one page for each
/// image, the size of the image at its resolution, as a picture of one page is shown. Nil for a file of one image or
/// one that cannot be read.
FOUNDATION_EXPORT NSData *_Nullable TSImagePagesPDFData(NSURL *url);

NS_ASSUME_NONNULL_END
