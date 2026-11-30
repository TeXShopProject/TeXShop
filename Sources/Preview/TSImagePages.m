// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSImagePages.h"
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>

static CGFloat TSImagePagesResolution(NSDictionary *properties, CFStringRef key)
{
    double resolution = [properties[(__bridge NSString *)key] doubleValue];
    return resolution > 0 ? resolution : 72.0;
}

typedef struct { CGImageRef image; CGSize size; } TSImagePage;

NSData *TSImagePagesPDFData(NSURL *url, BOOL sameSize)
{
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (source == NULL) return nil;
    size_t count = CGImageSourceGetCount(source);
    NSString *type = (__bridge NSString *)CGImageSourceGetType(source);
    if (count < 2 || ![type isEqual:@"public.tiff"]) { CFRelease(source); return nil; }
    TSImagePage *pages = calloc(count, sizeof(TSImagePage));
    size_t found = 0;
    CGSize largest = CGSizeZero;
    for (size_t i = 0; i < count; i++) {
        NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, i, NULL));
        NSInteger width = [properties[(__bridge NSString *)kCGImagePropertyPixelWidth] integerValue];
        NSInteger height = [properties[(__bridge NSString *)kCGImagePropertyPixelHeight] integerValue];
        if (width <= 0 || height <= 0) continue;
        // ImageIO turns the image as its orientation says, at its full size.
        NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(MAX(width, height))};
        CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, i, (__bridge CFDictionaryRef)options);
        if (image == NULL) continue;
        // The size comes from the stored pixels at their resolution, each way (the turned image may already be
        // scaled for a resolution that differs across and down); orientations 5 to 8 swap the sides.
        NSInteger orientation = [properties[(__bridge NSString *)kCGImagePropertyOrientation] integerValue];
        CGSize stored = CGSizeMake(width * 72.0 / TSImagePagesResolution(properties, kCGImagePropertyDPIWidth),
            height * 72.0 / TSImagePagesResolution(properties, kCGImagePropertyDPIHeight));
        CGSize size = (orientation >= 5 && orientation <= 8) ? CGSizeMake(stored.height, stored.width) : stored;
        pages[found++] = (TSImagePage){image, size};
        largest = CGSizeMake(MAX(largest.width, size.width), MAX(largest.height, size.height));
    }
    CFRelease(source);
    NSMutableData *data = nil;
    if (found > 1) {
        data = [NSMutableData data];
        CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
        CGContextRef context = CGPDFContextCreate(consumer, NULL, NULL);
        for (size_t i = 0; i < found; i++) {
            CGSize size = pages[i].size;
            CGRect box = CGRectMake(0, 0, sameSize ? largest.width : size.width, sameSize ? largest.height : size.height);
            NSDictionary *page = @{(__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&box length:sizeof box]};
            CGPDFContextBeginPage(context, (__bridge CFDictionaryRef)page);
            CGContextSaveGState(context);
            CGContextDrawImage(context, CGRectMake((box.size.width - size.width) / 2, (box.size.height - size.height) / 2, size.width, size.height), pages[i].image);
            CGContextRestoreGState(context);
            CGPDFContextEndPage(context);
        }
        CGPDFContextClose(context);
        CGContextRelease(context);
        CGDataConsumerRelease(consumer);
    }
    for (size_t i = 0; i < found; i++) CGImageRelease(pages[i].image);
    free(pages);
    return data;
}
