// SPDX-License-Identifier: GPL-2.0-or-later
// A TIFF of several pages becomes a PDF of those pages; a file of one image does not.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#import "TSImagePages.h"

static int failures;
#define CHECK(cond, name) do { if (!(cond)) { fprintf(stderr, "FAIL: %s\n", name); failures++; } } while (0)

static CGImageRef TSFilled(size_t width, size_t height, CGFloat red, CGFloat green, CGFloat blue)
{
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextSetRGBFillColor(context, red, green, blue, 1);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context); CGColorSpaceRelease(space);
    return image;
}

static NSURL *TSWrite(NSString *directory, NSString *name, CFStringRef type, NSArray *frames)
{
    NSURL *url = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:name]];
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, type, frames.count, NULL);
    for (NSArray *frame in frames) {
        CGImageRef image = TSFilled([frame[0] unsignedLongValue], [frame[1] unsignedLongValue], [frame[3] doubleValue], [frame[4] doubleValue], [frame[5] doubleValue]);
        NSDictionary *properties = @{(__bridge NSString *)kCGImagePropertyDPIWidth: frame[2], (__bridge NSString *)kCGImagePropertyDPIHeight: frame[2]};
        CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)properties);
        CGImageRelease(image);
    }
    CGImageDestinationFinalize(destination); CFRelease(destination);
    return url;
}

// The color in the middle of a page of the PDF.
static void TSCenterColor(CGPDFPageRef page, CGFloat rgb[3])
{
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    unsigned char pixels[4 * 9] = {0};
    CGContextRef context = CGBitmapContextCreate(pixels, 3, 3, 8, 12, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGRect box = CGPDFPageGetBoxRect(page, kCGPDFMediaBox);
    CGContextScaleCTM(context, 3 / box.size.width, 3 / box.size.height);
    CGContextDrawPDFPage(context, page);
    for (int i = 0; i < 3; i++) rgb[i] = pixels[4 * 4 + i] / 255.0;
    CGContextRelease(context); CGColorSpaceRelease(space);
}

int main(int argc __unused, const char **argv)
{
    @autoreleasepool {
        NSString *directory = @(argv[1]);
        NSURL *three = TSWrite(directory, @"three.tiff", CFSTR("public.tiff"), @[
            @[@600, @800, @144, @1, @0, @0], @[@600, @800, @144, @0, @1, @0], @[@300, @200, @72, @0, @0, @1]]);
        NSURL *one = TSWrite(directory, @"one.tiff", CFSTR("public.tiff"), @[@[@60, @80, @72, @1, @0, @0]]);
        NSURL *png = TSWrite(directory, @"one.png", CFSTR("public.png"), @[@[@60, @80, @72, @1, @0, @0]]);
        CHECK(TSImagePagesPDFData(one) == nil, "A TIFF of one page stays a picture");
        CHECK(TSImagePagesPDFData(png) == nil, "A PNG stays a picture");
        CHECK(TSImagePagesPDFData([NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"missing.tiff"]]) == nil, "A missing file gives nothing");
        NSData *data = TSImagePagesPDFData(three);
        CHECK(data != nil, "A TIFF of three pages gives a PDF");
        CGDataProviderRef provider = data ? CGDataProviderCreateWithCFData((__bridge CFDataRef)data) : NULL;
        CGPDFDocumentRef pdf = provider ? CGPDFDocumentCreateWithProvider(provider) : NULL;
        CHECK(pdf != NULL && CGPDFDocumentGetNumberOfPages(pdf) == 3, "One PDF page for each page of the TIFF");
        if (pdf != NULL && CGPDFDocumentGetNumberOfPages(pdf) == 3) {
            CGRect first = CGPDFPageGetBoxRect(CGPDFDocumentGetPage(pdf, 1), kCGPDFMediaBox);
            CGRect last = CGPDFPageGetBoxRect(CGPDFDocumentGetPage(pdf, 3), kCGPDFMediaBox);
            CHECK(fabs(first.size.width - 300) < 0.01 && fabs(first.size.height - 400) < 0.01, "A page has the size of its image at its resolution");
            CHECK(fabs(last.size.width - 300) < 0.01 && fabs(last.size.height - 200) < 0.01, "Each page keeps its own size and resolution");
            CGFloat expected[3][3] = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}};
            for (size_t p = 0; p < 3; p++) {
                CGFloat rgb[3]; TSCenterColor(CGPDFDocumentGetPage(pdf, p + 1), rgb);
                BOOL same = YES; for (int i = 0; i < 3; i++) if (fabs(rgb[i] - expected[p][i]) > 0.1) same = NO;
                CHECK(same, "The pages are in the order of the TIFF and show its images");
            }
        }
        if (pdf) CGPDFDocumentRelease(pdf);
        if (provider) CGDataProviderRelease(provider);
        printf("image pages: %d failures\n", failures);
    }
    return failures ? 1 : 0;
}
