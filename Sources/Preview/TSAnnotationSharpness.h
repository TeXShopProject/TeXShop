// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationSharpness.h
 *
 * PDFKit draws each annotation into a picture of one pixel per point of the page and lays it
 * over the page, so that annotations look coarse at any magnification and on a Retina display.
 * This gives the pictures the resolution of the view.
 */

#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TSAnnotationSharpness : NSObject

/// Keeps the annotations of a view sharp from now on. It may be called again.
+ (void)installInView:(PDFView *)view;

/// The pixels per point for a view with this many pixels per point of the page, and pictures
/// with this area in square points: a power of two, so that a magnification in progress draws
/// them again only now and then, and less where they would take too much memory.
+ (CGFloat)scaleForPixelsPerPoint:(CGFloat)pixels area:(CGFloat)area;

- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
