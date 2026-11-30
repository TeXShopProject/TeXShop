// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

/// The pages of a TIFF of several pages as a PDF with one page for each image, the size of the image at its resolution
/// and turned as its orientation says, as a picture of one page is shown. Nil for a TIFF of one page, a file of another
/// kind (an animated PNG stays a picture) or one that cannot be read.
///
/// With `sameSize`, every page has the width of the widest image and the height of the tallest, the image in its
/// middle: the window of an image file draws all pages in the frame of one. Print uses the pages as they are.
FOUNDATION_EXPORT NSData *_Nullable TSImagePagesPDFData(NSURL *url, BOOL sameSize);

NS_ASSUME_NONNULL_END
