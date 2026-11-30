// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSImagePages.h"
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>

static CGFloat TSImagePagesResolution(NSDictionary *properties, CFStringRef key)
{
    double resolution = [properties[(__bridge NSString *)key] doubleValue];
    return resolution > 0 ? resolution : 72.0;
}

NSData *TSImagePagesPDFData(NSURL *url)
{
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (source == NULL) return nil;
    size_t count = CGImageSourceGetCount(source);
    if (count < 2) { CFRelease(source); return nil; }
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGContextRef context = consumer ? CGPDFContextCreate(consumer, NULL, NULL) : NULL;
    size_t pages = 0;
    for (size_t i = 0; context != NULL && i < count; i++) {
        CGImageRef image = CGImageSourceCreateImageAtIndex(source, i, NULL);
        if (image == NULL) continue;
        NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, i, NULL));
        CGRect box = CGRectMake(0, 0, CGImageGetWidth(image) * 72.0 / TSImagePagesResolution(properties, kCGImagePropertyDPIWidth),
            CGImageGetHeight(image) * 72.0 / TSImagePagesResolution(properties, kCGImagePropertyDPIHeight));
        NSDictionary *page = @{(__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&box length:sizeof box]};
        CGPDFContextBeginPage(context, (__bridge CFDictionaryRef)page);
        CGContextDrawImage(context, box, image);
        CGPDFContextEndPage(context);
        CGImageRelease(image);
        pages++;
    }
    if (context != NULL) { CGPDFContextClose(context); CGContextRelease(context); }
    if (consumer != NULL) CGDataConsumerRelease(consumer);
    CFRelease(source);
    return pages > 1 ? data : nil;
}
