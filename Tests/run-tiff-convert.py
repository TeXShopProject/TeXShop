#!/usr/bin/env python3
"""File > Convert TIFF: every page becomes a PNG, made with ImageIO in TeXShop itself.

Compiles Sources/Document/TSTIFFConverter.m with a probe that makes its TIFF files with ImageIO in its own
temporary folder and checks the PNG files: names, pixels after the orientation, depth, color model, straight
alpha, resolution, permissions, and the files that are never replaced (folders, links, the selected TIFF
files, PNG files written earlier in the same conversion). Checks that sipswrap is gone.
No window, panel or alert is shown.
Run with a mutation name as the argument to check that the probe notices it; --mutations runs them all.
"""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = 'Sources/Document/TSTIFFConverter.m'

MUTATIONS = {
    'no-rotation': ('        uint8_t rotation = kRotate0DegreesClockwise;\n        BOOL horizontal = NO, vertical = NO;\n        switch (orientation) {',
                    '        uint8_t rotation = kRotate0DegreesClockwise;\n        BOOL horizontal = NO, vertical = NO;\n        switch (0) {'),
    'wrong-5': ('            case 5: rotation = kRotate90DegreesClockwise; horizontal = YES; break;', '            case 5: rotation = kRotate90DegreesClockwise; vertical = YES; break;'),
    'eight-bit-only': ('uint32_t component = (CGImageGetBitsPerComponent(image) > 8) ? 16 : 8;', 'uint32_t component = 8;'),
    'dpi-not-swapped': ('        if (orientation >= 5) {\n            id swap = dpiWidth;', '        if (NO) {\n            id swap = dpiWidth;'),
    'first-page-only': ('    for (size_t page = 0; page < count; page++) {', '    for (size_t page = 0; page < MIN(count, 1); page++) {'),
    'links-followed': ('    if (lstat(output.fileSystemRepresentation, &info) != 0) {', '    if (stat(output.fileSystemRepresentation, &info) != 0) {'),
    'no-start-identity': ('    NSString *protectedInput = [starts ownerOf:existing] ?: [reads ownerOf:existing];', '    NSString *protectedInput = [reads ownerOf:existing];'),
    'no-read-identity': ('    NSString *protectedInput = [starts ownerOf:existing] ?: [reads ownerOf:existing];', '    NSString *protectedInput = [starts ownerOf:existing];'),
    'no-current-identity': ('                if ((current.device == existing.device) && (current.inode == existing.inode)) {', '                if (NO) {'),
    'enoent-blocks': ('            } else if (errno != ENOENT) {', '            } else {'),
    'unverifiable-ignored': ('                return TSProblem(TSTIFFProblemUnverifiable, input, page, output, selected, TSErrorText(errno));', '                continue;'),
    'later-overwrites': ('    NSString *earlier = [written ownerOf:existing];', '    NSString *earlier = nil;'),
    'fifo-waits': ('open(path.fileSystemRepresentation, O_RDONLY | O_NONBLOCK)', 'open(path.fileSystemRepresentation, O_RDONLY)'),
    'reads-by-name': ('    CGImageSourceRef source = CGImageSourceCreateWithDataProvider(provider, NULL);',
                      '    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);'),
    'fixed-mode': ('O_CREAT | O_EXCL | O_WRONLY, 0666)', 'O_CREAT | O_EXCL | O_WRONLY, 0644)'),
    'temporary-named-after-png': ('[NSString stringWithFormat:@".texshop-%@.tmp", NSUUID.UUID.UUIDString]',
                                  '[NSString stringWithFormat:@".%@.%@.tmp", output.lastPathComponent, NSUUID.UUID.UUIDString]'),
    'consumer-drops-bytes': ('        ssize_t done = write(target->descriptor, bytes, left);', '        ssize_t done = write(target->descriptor, bytes, 0) + (ssize_t)left;'),
}

PROBE = r'''
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <Accelerate/Accelerate.h>
#import "TSTIFFConverter.h"
#include <sys/stat.h>
#include <unistd.h>

static int failures = 0;
static void check(BOOL ok, NSString *message) {
    if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", message.UTF8String); }
    else printf("PASS: %s\n", message.UTF8String);
}
static NSString *base;
static NSString *P(NSString *name) { return [base stringByAppendingPathComponent:name]; }
static NSFileManager *fm;

// An image of w x h pixels with channels per pixel of bpc bits, straight (AlphaLast) or premultiplied alpha.
static CGImageRef MakeImage(size_t w, size_t h, size_t bpc, CGColorSpaceRef space, CGImageAlphaInfo alpha, uint16_t (^value)(size_t x, size_t y, size_t c)) {
    size_t colors = CGColorSpaceGetNumberOfComponents(space);
    size_t channels = colors + ((alpha == kCGImageAlphaNone) ? 0 : 1);
    size_t row = w * channels * bpc / 8;
    NSMutableData *data = [NSMutableData dataWithLength:row * h];
    for (size_t y = 0; y < h; y++)
        for (size_t x = 0; x < w; x++)
            for (size_t c = 0; c < channels; c++) {
                uint16_t v = value(x, y, c);
                if (bpc == 8) ((uint8_t *)data.mutableBytes)[y * row + x * channels + c] = (uint8_t)v;
                else ((uint16_t *)data.mutableBytes)[(y * row) / 2 + x * channels + c] = v;
            }
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGBitmapInfo info = (CGBitmapInfo)alpha | ((bpc == 16) ? kCGBitmapByteOrder16Host : kCGBitmapByteOrderDefault);
    CGImageRef image = CGImageCreate(w, h, bpc, bpc * channels, row, space, info, provider, NULL, NO, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    return image;
}

static void WriteTIFF(NSString *path, NSArray *images, NSArray<NSNumber *> *orientations, NSArray *dpis) {
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.tiff"), images.count, NULL);
    for (NSUInteger i = 0; i < images.count; i++) {
        NSMutableDictionary *p = [NSMutableDictionary dictionary];
        if (orientations[i].intValue > 0) p[(NSString *)kCGImagePropertyOrientation] = orientations[i];
        if (dpis) { p[(NSString *)kCGImagePropertyDPIWidth] = dpis[i][0]; p[(NSString *)kCGImagePropertyDPIHeight] = dpis[i][1]; }
        CGImageDestinationAddImage(d, (__bridge CGImageRef)images[i], (__bridge CFDictionaryRef)p);
    }
    CGImageDestinationFinalize(d);
    CFRelease(d);
}

static CGImageRef ReadImage(NSString *path, NSDictionary **properties) {
    CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (s == NULL) return NULL;
    CGImageRef image = CGImageSourceCreateImageAtIndex(s, 0, NULL);
    if (properties) *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 0, NULL));
    CFRelease(s);
    return image;
}

// The samples of an image as 16 bit straight values in its own color space (8 bit values times 257).
static NSData *Samples(CGImageRef image, size_t *channels) {
    CGColorSpaceRef space = CGImageGetColorSpace(image);
    BOOL gray = CGColorSpaceGetModel(space) == kCGColorSpaceModelMonochrome;
    *channels = gray ? 2 : 4;
    vImage_CGImageFormat format = { 16, (uint32_t)(16 * *channels), space, (CGBitmapInfo)kCGImageAlphaLast | kCGBitmapByteOrder16Host, 0, NULL, kCGRenderingIntentDefault };
    vImage_Buffer buffer;
    if (vImageBuffer_InitWithCGImage(&buffer, &format, NULL, image, kvImageNoFlags) != kvImageNoError) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:buffer.width * buffer.height * *channels * 2];
    for (size_t y = 0; y < buffer.height; y++)
        memcpy((char *)data.mutableBytes + y * buffer.width * *channels * 2, (char *)buffer.data + y * buffer.rowBytes, buffer.width * *channels * 2);
    free(buffer.data);
    return data;
}
static uint16_t S(NSData *d, size_t w, size_t ch, size_t x, size_t y, size_t c) { return ((const uint16_t *)d.bytes)[(y * w + x) * ch + c]; }

// Where the pixel (x, y) of the image as shown comes from in the stored image of w x h (EXIF orientation).
static void Stored(int o, size_t w, size_t h, size_t x, size_t y, size_t *sx, size_t *sy) {
    switch (o) {
        case 2: *sx = w - 1 - x; *sy = y; break;
        case 3: *sx = w - 1 - x; *sy = h - 1 - y; break;
        case 4: *sx = x; *sy = h - 1 - y; break;
        case 5: *sx = y; *sy = x; break;
        case 6: *sx = y; *sy = h - 1 - x; break;
        case 7: *sx = w - 1 - y; *sy = h - 1 - x; break;
        case 8: *sx = w - 1 - y; *sy = x; break;
        default: *sx = x; *sy = y; break;
    }
}

static NSString *Content(NSString *path) { return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL]; }
static BOOL IsPNG(NSString *path) { NSData *d = [NSData dataWithContentsOfFile:path]; return d.length > 8 && memcmp(d.bytes, "\x89PNG", 4) == 0; }
static BOOL IsTIFF(NSString *path) { NSData *d = [NSData dataWithContentsOfFile:path]; return d.length > 4 && (memcmp(d.bytes, "MM", 2) == 0 || memcmp(d.bytes, "II", 2) == 0); }
static NSArray<TSTIFFProblem *> *Convert(NSArray<NSString *> *names) {
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *n in names) [paths addObject:P(n)];
    return [TSTIFFConverter convertFiles:paths];
}
static NSString *Kinds(NSArray<TSTIFFProblem *> *problems) {
    NSMutableArray *k = [NSMutableArray array];
    for (TSTIFFProblem *p in problems) [k addObject:[NSString stringWithFormat:@"%ld:%@:%ld", (long)p.kind, p.output.lastPathComponent ?: @"-", (long)p.page]];
    return [k componentsJoinedByString:@","];
}

int main(int argc, char **argv) { @autoreleasepool {
    base = [@(argv[1]) stringByStandardizingPath];
    fm = [NSFileManager defaultManager];
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorSpaceRef p3 = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    CGColorSpaceRef gray = CGColorSpaceCreateWithName(kCGColorSpaceGenericGrayGamma2_2);
    CGColorSpaceRef cmyk = CGColorSpaceCreateWithName(kCGColorSpaceGenericCMYK);
    // An asymmetric 3 x 2 picture: every pixel different.
    uint16_t (^rgba8)(size_t, size_t, size_t) = ^uint16_t(size_t x, size_t y, size_t c) { return c == 3 ? 255 - 40 * (x + 3 * y) : 10 + 40 * c + 7 * x + 60 * y; };

    // Orientations 1-8: the pixels of the picture as shown, no orientation in the PNG, the resolution of each axis.
    for (int o = 1; o <= 8; o++) {
        NSString *name = [NSString stringWithFormat:@"o%d.tif", o];
        CGImageRef image = MakeImage(3, 2, 8, srgb, kCGImageAlphaLast, rgba8);
        WriteTIFF(P(name), @[(__bridge id)image], @[@(o)], @[@[@72, @144]]);
        NSArray *problems = Convert(@[name]);
        NSDictionary *props = nil;
        CGImageRef out = ReadImage(P([NSString stringWithFormat:@"o%d.png", o]), &props);
        size_t ch = 0, w = (o >= 5) ? 2 : 3, h = (o >= 5) ? 3 : 2;
        NSData *got = out ? Samples(out, &ch) : nil;
        BOOL ok = problems.count == 0 && out && CGImageGetWidth(out) == w && CGImageGetHeight(out) == h && ch == 4;
        for (size_t y = 0; ok && y < h; y++)
            for (size_t x = 0; ok && x < w; x++) {
                size_t sx, sy; Stored(o, 3, 2, x, y, &sx, &sy);
                for (size_t c = 0; c < 4; c++) ok = ok && S(got, w, 4, x, y, c) == rgba8(sx, sy, c) * 257;
            }
        int orientation = [props[(NSString *)kCGImagePropertyOrientation] intValue];
        double dw = [props[(NSString *)kCGImagePropertyDPIWidth] doubleValue], dh = [props[(NSString *)kCGImagePropertyDPIHeight] doubleValue];
        BOOL dpi = (o >= 5) ? (fabs(dw - 144) < 1 && fabs(dh - 72) < 1) : (fabs(dw - 72) < 1 && fabs(dh - 144) < 1);
        check(ok && orientation <= 1 && dpi, [NSString stringWithFormat:@"orientation %d: pixels as shown, straight alpha kept, no orientation, resolution %g x %g", o, dw, dh]);
        CGImageRelease(image); CGImageRelease(out);
    }

    // 16 bit gray and RGB keep their depth, model and samples, also when turned; Display P3 stays P3.
    uint16_t (^g16)(size_t, size_t, size_t) = ^uint16_t(size_t x, size_t y, size_t c) { return (uint16_t)(1000 + 9001 * x + 20011 * y + 3 * c); };
    for (int o = 1; o <= 6; o += 5) {
        CGImageRef image = MakeImage(3, 2, 16, gray, kCGImageAlphaNone, g16);
        NSString *name = [NSString stringWithFormat:@"gray16-%d.tif", o];
        WriteTIFF(P(name), @[(__bridge id)image], @[@(o)], nil);
        Convert(@[name]);
        CGImageRef out = ReadImage(P([NSString stringWithFormat:@"gray16-%d.png", o]), NULL);
        size_t ch = 0, w = (o == 6) ? 2 : 3, h = (o == 6) ? 3 : 2;
        NSData *got = out ? Samples(out, &ch) : nil;
        BOOL ok = out && CGImageGetBitsPerComponent(out) == 16 && CGColorSpaceGetModel(CGImageGetColorSpace(out)) == kCGColorSpaceModelMonochrome && ch == 2;
        for (size_t y = 0; ok && y < h; y++)
            for (size_t x = 0; ok && x < w; x++) {
                size_t sx, sy; Stored(o, 3, 2, x, y, &sx, &sy);
                ok = S(got, w, 2, x, y, 0) == g16(sx, sy, 0) && S(got, w, 2, x, y, 1) == 65535;
            }
        check(ok, [NSString stringWithFormat:@"16 bit gray, orientation %d: depth, gray model and samples kept", o]);
        CGImageRelease(image); CGImageRelease(out);

        image = MakeImage(3, 2, 16, p3, kCGImageAlphaNone, g16);
        name = [NSString stringWithFormat:@"rgb16-%d.tif", o];
        WriteTIFF(P(name), @[(__bridge id)image], @[@(o)], nil);
        Convert(@[name]);
        out = ReadImage(P([NSString stringWithFormat:@"rgb16-%d.png", o]), NULL);
        got = out ? Samples(out, &ch) : nil;
        CFStringRef spaceName = out ? CGColorSpaceCopyName(CGImageGetColorSpace(out)) : NULL;
        ok = out && CGImageGetBitsPerComponent(out) == 16 && ch == 4;
        for (size_t y = 0; ok && y < h; y++)
            for (size_t x = 0; ok && x < w; x++) {
                size_t sx, sy; Stored(o, 3, 2, x, y, &sx, &sy);
                for (size_t c = 0; c < 3; c++) ok = ok && S(got, w, 4, x, y, c) == g16(sx, sy, c);
            }
        check(ok && spaceName && CFEqual(spaceName, kCGColorSpaceDisplayP3), [NSString stringWithFormat:@"16 bit Display P3, orientation %d: depth, color space and samples kept (%@)", o, spaceName]);
        if (spaceName) CFRelease(spaceName);
        CGImageRelease(image); CGImageRelease(out);
    }

    // Premultiplied alpha becomes straight once; CMYK becomes RGB.
    for (int o = 1; o <= 6; o += 5) {
        CGImageRef image = MakeImage(1, 1, 8, srgb, kCGImageAlphaPremultipliedLast, ^uint16_t(size_t x, size_t y, size_t c) { return (uint16_t[]){100, 50, 0, 128}[c]; });
        NSString *name = [NSString stringWithFormat:@"premultiplied-%d.tif", o];
        WriteTIFF(P(name), @[(__bridge id)image], @[@(o)], nil);
        Convert(@[name]);
        CGImageRef out = ReadImage(P([NSString stringWithFormat:@"premultiplied-%d.png", o]), NULL);
        size_t ch = 0;
        NSData *got = out ? Samples(out, &ch) : nil;
        int r = got ? S(got, 1, ch, 0, 0, 0) / 257 : -1, a = got ? S(got, 1, ch, 0, 0, 3) / 257 : -1;
        check(abs(r - 199) <= 2 && a == 128, [NSString stringWithFormat:@"premultiplied alpha, orientation %d: straight color %d with alpha %d", o, r, a]);
        CGImageRelease(image); CGImageRelease(out);

        image = MakeImage(2, 1, 8, cmyk, kCGImageAlphaNone, ^uint16_t(size_t x, size_t y, size_t c) { return (uint16_t)(c == 0 ? 200 : 20 * x); });
        name = [NSString stringWithFormat:@"cmyk-%d.tif", o];
        WriteTIFF(P(name), @[(__bridge id)image], @[@(o)], nil);
        NSArray *problems = Convert(@[name]);
        out = ReadImage(P([NSString stringWithFormat:@"cmyk-%d.png", o]), NULL);
        check(problems.count == 0 && out && CGColorSpaceGetModel(CGImageGetColorSpace(out)) == kCGColorSpaceModelRGB,
              [NSString stringWithFormat:@"CMYK, orientation %d: an RGB PNG", o]);
        CGImageRelease(image); CGImageRelease(out);
    }

    // Pages: <name>-0.png ... in the order of the file; a single page: <name>.png.
    CGImageRef a = MakeImage(1, 1, 8, srgb, kCGImageAlphaLast, rgba8), b = MakeImage(2, 1, 8, srgb, kCGImageAlphaLast, rgba8), c = MakeImage(3, 1, 8, srgb, kCGImageAlphaLast, rgba8);
    WriteTIFF(P(@"pages.tif"), @[(__bridge id)a, (__bridge id)b, (__bridge id)c], @[@1, @6, @1], nil);
    NSArray<TSTIFFProblem *> *problems = Convert(@[@"pages.tif"]);
    CGImageRef p0 = ReadImage(P(@"pages-0.png"), NULL), p1 = ReadImage(P(@"pages-1.png"), NULL), p2 = ReadImage(P(@"pages-2.png"), NULL);
    check(problems.count == 0 && ![fm fileExistsAtPath:P(@"pages.png")] && CGImageGetWidth(p0) == 1 && CGImageGetHeight(p1) == 2 && CGImageGetWidth(p2) == 3,
          @"three pages: pages-0.png, pages-1.png (turned), pages-2.png");
    CGImageRelease(p0); CGImageRelease(p1); CGImageRelease(p2);
    check([[TSTIFFConverter outputPathsForInput:@"/x/a.b.tiff" pageCount:1] isEqualToArray:@[@"/x/a.b.png"]]
          && [[TSTIFFConverter outputPathsForInput:@"/x/a.tif" pageCount:2] isEqualToArray:@[@"/x/a-0.png", @"/x/a-1.png"]], @"output names");

    // An existing PNG is replaced; a new file has the permissions of the umask.
    WriteTIFF(P(@"one.tif"), @[(__bridge id)a], @[@1], nil);
    [@"old" writeToFile:P(@"one.png") atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    chmod(P(@"one.png").fileSystemRepresentation, 0600);
    [fm linkItemAtPath:P(@"one.png") toPath:P(@"one-other-name.png") error:NULL];
    mode_t old = umask(027);
    problems = Convert(@[@"one.tif"]);
    struct stat info; stat(P(@"one.png").fileSystemRepresentation, &info);
    check(problems.count == 0 && IsPNG(P(@"one.png")) && (info.st_mode & 0777) == 0640 && [Content(P(@"one-other-name.png")) isEqualToString:@"old"],
          [NSString stringWithFormat:@"an existing PNG is replaced by name only (its other hard link keeps the old file), permissions from the umask: %o", info.st_mode & 0777]);
    umask(0);
    [fm removeItemAtPath:P(@"one.png") error:NULL];
    Convert(@[@"one.tif"]);
    stat(P(@"one.png").fileSystemRepresentation, &info);
    check((info.st_mode & 0777) == 0666, [NSString stringWithFormat:@"a new PNG with umask 0 is 0666: %o", info.st_mode & 0777]);
    umask(old);

    // Something that is not a regular file has the name of the PNG: nothing is written, it is left as it is.
    NSArray *places = @[@"folder", @"link-to-file", @"link-to-input", @"broken-link", @"link-to-folder"];
    for (NSString *place in places) {
        NSString *tif = [place stringByAppendingPathExtension:@"tif"], *png = [place stringByAppendingPathExtension:@"png"];
        WriteTIFF(P(tif), @[(__bridge id)a], @[@1], nil);
        [@"kept" writeToFile:P(@"target.txt") atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        [fm createDirectoryAtPath:P(@"target-folder") withIntermediateDirectories:YES attributes:nil error:NULL];
        if ([place isEqualToString:@"folder"]) [fm createDirectoryAtPath:P(png) withIntermediateDirectories:YES attributes:nil error:NULL];
        if ([place isEqualToString:@"link-to-file"]) [fm createSymbolicLinkAtPath:P(png) withDestinationPath:P(@"target.txt") error:NULL];
        if ([place isEqualToString:@"link-to-input"]) [fm createSymbolicLinkAtPath:P(png) withDestinationPath:P(tif) error:NULL];
        if ([place isEqualToString:@"broken-link"]) [fm createSymbolicLinkAtPath:P(png) withDestinationPath:P(@"nowhere") error:NULL];
        if ([place isEqualToString:@"link-to-folder"]) [fm createSymbolicLinkAtPath:P(png) withDestinationPath:P(@"target-folder") error:NULL];
        problems = Convert(@[tif]);
        BOOL kept = [Content(P(@"target.txt")) isEqualToString:@"kept"] && IsTIFF(P(tif)) && ![fm fileExistsAtPath:P(@"nowhere")];
        check(problems.count == 1 && problems[0].kind == TSTIFFProblemFailed && kept, [NSString stringWithFormat:@"%@ at the name of the PNG: not written, left as it is", place]);
    }

    // The PNG would replace the selected TIFF: through a link, or a hard link of the input.
    WriteTIFF(P(@"x.png"), @[(__bridge id)a], @[@1], nil);
    [fm createSymbolicLinkAtPath:P(@"x.tif") withDestinationPath:P(@"x.png") error:NULL];
    problems = Convert(@[@"x.tif"]);
    check(problems.count == 1 && problems[0].kind == TSTIFFProblemInputProtected && IsTIFF(P(@"x.png")), @"x.tif linked to x.png: the TIFF is kept");
    WriteTIFF(P(@"h.tif"), @[(__bridge id)a], @[@1], nil);
    [fm linkItemAtPath:P(@"h.tif") toPath:P(@"h.png") error:NULL];
    problems = Convert(@[@"h.tif"]);
    check(problems.count == 1 && problems[0].kind == TSTIFFProblemInputProtected && IsTIFF(P(@"h.png")), @"h.png a hard link of h.tif: the TIFF is kept");

    // Two inputs with the same PNG: the first one written is kept, in either order.
    for (int order = 0; order < 2; order++) {
        NSString *folder = [NSString stringWithFormat:@"same%d", order];
        [fm createDirectoryAtPath:P(folder) withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *three = [folder stringByAppendingPathComponent:@"図.tif"], *one = [folder stringByAppendingPathComponent:@"図-0.tiff"];
        WriteTIFF(P(three), @[(__bridge id)a, (__bridge id)b, (__bridge id)c], @[@1, @1, @1], nil);
        WriteTIFF(P(one), @[(__bridge id)c], @[@1], nil);
        problems = Convert(order == 0 ? @[three, one] : @[one, three]);
        CGImageRef first = ReadImage(P([folder stringByAppendingPathComponent:@"図-0.png"]), NULL);
        size_t width = CGImageGetWidth(first);
        BOOL ok = problems.count == 1 && problems[0].kind == TSTIFFProblemAlreadyWritten
            && (order == 0 ? (width == 1 && [problems[0].input hasSuffix:@"図-0.tiff"]) : (width == 3 && [problems[0].input hasSuffix:@"図.tif"] && problems[0].page == 0));
        check(ok && [fm fileExistsAtPath:P([folder stringByAppendingPathComponent:@"図-2.png"])],
              [NSString stringWithFormat:@"図.tif (3 pages) and 図-0.tiff, %@ first: the first PNG written is kept (%@)", order == 0 ? @"図.tif" : @"図-0.tiff", Kinds(problems)]);
        CGImageRelease(first);
    }
    // Names that are the same file on this volume (case, Unicode normalization) are compared by the file system.
    [fm createDirectoryAtPath:P(@"case") withIntermediateDirectories:YES attributes:nil error:NULL];
    WriteTIFF(P(@"case/a.tif"), @[(__bridge id)a], @[@1], nil);
    WriteTIFF(P(@"case/A.tiff"), @[(__bridge id)b], @[@1], nil);
    BOOL caseInsensitive = [fm fileExistsAtPath:P(@"case/A.tif")];
    problems = Convert(@[@"case/a.tif", @"case/A.tiff"]);
    check(caseInsensitive ? (problems.count == 1 && problems[0].kind == TSTIFFProblemAlreadyWritten) : (problems.count == 0),
          [NSString stringWithFormat:@"a.tif and A.tiff on a %@ volume: %@", caseInsensitive ? @"case-insensitive" : @"case-sensitive", Kinds(problems)]);
    [fm createDirectoryAtPath:P(@"nf") withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *nfc = [@"nf/é" precomposedStringWithCanonicalMapping], *nfd = [@"nf/é" decomposedStringWithCanonicalMapping];
    WriteTIFF(P([nfc stringByAppendingString:@".tif"]), @[(__bridge id)a], @[@1], nil);
    WriteTIFF(P([nfd stringByAppendingString:@".tiff"]), @[(__bridge id)b], @[@1], nil);
    BOOL sameName = [fm fileExistsAtPath:P([nfd stringByAppendingString:@".tif"])];
    problems = Convert(@[[nfc stringByAppendingString:@".tif"], [nfd stringByAppendingString:@".tiff"]]);
    check(sameName ? (problems.count == 1 && problems[0].kind == TSTIFFProblemAlreadyWritten) : (problems.count == 0),
          [NSString stringWithFormat:@"NFC and NFD names (%@ by this volume): %@", sameName ? @"the same" : @"different", Kinds(problems)]);

    // Another selected TIFF disappears during the conversion: the other PNG is still replaced.
    WriteTIFF(P(@"gone.tif"), @[(__bridge id)a], @[@1], nil);
    WriteTIFF(P(@"ok.tif"), @[(__bridge id)b], @[@1], nil);
    [@"old" writeToFile:P(@"ok.png") atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    TSTIFFConverter.stageHook = ^(TSTIFFConversionStage stage, NSString *path) {
        if (stage == TSTIFFStageBeforeChecking && [path hasSuffix:@"/ok.png"]) [fm moveItemAtPath:P(@"gone.tif") toPath:P(@"moved-away.tif") error:NULL];
    };
    problems = Convert(@[@"gone.tif", @"ok.tif"]);
    check(problems.count == 0 && IsPNG(P(@"ok.png")), [NSString stringWithFormat:@"a selected TIFF that disappeared does not keep another PNG from being replaced: %@", Kinds(problems)]);

    // Another selected TIFF cannot be checked: the existing PNG is kept, and the alert says why.
    [fm createDirectoryAtPath:P(@"locked") withIntermediateDirectories:YES attributes:nil error:NULL];
    WriteTIFF(P(@"locked/real.tif"), @[(__bridge id)a], @[@1], nil);
    [fm createSymbolicLinkAtPath:P(@"lk.tif") withDestinationPath:P(@"locked/real.tif") error:NULL];
    WriteTIFF(P(@"ok2.tif"), @[(__bridge id)b], @[@1], nil);
    [@"old" writeToFile:P(@"ok2.png") atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    TSTIFFConverter.stageHook = ^(TSTIFFConversionStage stage, NSString *path) {
        if (stage == TSTIFFStageBeforeChecking && [path hasSuffix:@"/ok2.png"]) chmod(P(@"locked").fileSystemRepresentation, 0);
    };
    problems = Convert(@[@"lk.tif", @"ok2.tif"]);
    chmod(P(@"locked").fileSystemRepresentation, 0755);
    NSString *report = [TSTIFFConverter reportForProblems:problems];
    check(problems.count == 1 && problems[0].kind == TSTIFFProblemUnverifiable && [Content(P(@"ok2.png")) isEqualToString:@"old"]
          && [report containsString:@"lk.tif"] && [report containsString:[NSString stringWithUTF8String:strerror(EACCES)]],
          [NSString stringWithFormat:@"a selected TIFF that cannot be checked keeps the existing PNG; the alert names it and the error: %@", report]);

    // The input link points at the PNG name when it is opened and is moved before the check: the TIFF read is kept.
    WriteTIFF(P(@"original.tif"), @[(__bridge id)a], @[@1], nil);
    WriteTIFF(P(@"r.png"), @[(__bridge id)b], @[@1], nil);
    [fm createSymbolicLinkAtPath:P(@"r.tif") withDestinationPath:P(@"original.tif") error:NULL];
    TSTIFFConverter.stageHook = ^(TSTIFFConversionStage stage, NSString *path) {
        if (stage == TSTIFFStageBeforeOpening && [path hasSuffix:@"/r.tif"]) {
            [fm removeItemAtPath:P(@"r.tif") error:NULL];
            [fm createSymbolicLinkAtPath:P(@"r.tif") withDestinationPath:P(@"r.png") error:NULL];
        }
        if (stage == TSTIFFStageBeforeChecking && [path hasSuffix:@"/r.png"]) [fm moveItemAtPath:P(@"r.tif") toPath:P(@"r-moved.tif") error:NULL];
    };
    problems = Convert(@[@"r.tif"]);
    check(problems.count == 1 && problems[0].kind == TSTIFFProblemInputProtected && IsTIFF(P(@"r.png")),
          [NSString stringWithFormat:@"the TIFF that was read is kept although its name is gone at the check: %@", Kinds(problems)]);
    // The input link pointed at the PNG name when the conversion started and points elsewhere when it is read.
    WriteTIFF(P(@"s.png"), @[(__bridge id)a], @[@1], nil);
    WriteTIFF(P(@"s-other.tif"), @[(__bridge id)b], @[@1], nil);
    [fm createSymbolicLinkAtPath:P(@"s.tif") withDestinationPath:P(@"s.png") error:NULL];
    TSTIFFConverter.stageHook = ^(TSTIFFConversionStage stage, NSString *path) {
        if (stage == TSTIFFStageBeforeOpening && [path hasSuffix:@"/s.tif"]) {
            [fm removeItemAtPath:P(@"s.tif") error:NULL];
            [fm createSymbolicLinkAtPath:P(@"s.tif") withDestinationPath:P(@"s-other.tif") error:NULL];
        }
    };
    problems = Convert(@[@"s.tif"]);
    check(problems.count == 1 && problems[0].kind == TSTIFFProblemInputProtected && IsTIFF(P(@"s.png")),
          [NSString stringWithFormat:@"the TIFF the input named when the conversion started is kept: %@", Kinds(problems)]);
    // The TIFF is read through the file that was opened, not by its name again.
    WriteTIFF(P(@"q.tif"), @[(__bridge id)b], @[@1], nil);
    TSTIFFConverter.stageHook = ^(TSTIFFConversionStage stage, NSString *path) {
        if (stage == TSTIFFStageOpened && [path hasSuffix:@"/q.tif"]) [fm moveItemAtPath:P(@"q.tif") toPath:P(@"q-moved.tif") error:NULL];
    };
    problems = Convert(@[@"q.tif"]);
    check(problems.count == 0 && IsPNG(P(@"q.png")), [NSString stringWithFormat:@"the opened file is read although its name is gone: %@", Kinds(problems)]);
    // The input becomes a hard link of the PNG name after the temporary PNG is written.
    WriteTIFF(P(@"k.tif"), @[(__bridge id)a], @[@1], nil);
    TSTIFFConverter.stageHook = ^(TSTIFFConversionStage stage, NSString *path) {
        if (stage == TSTIFFStageBeforeChecking && [path hasSuffix:@"/k.png"]) [fm linkItemAtPath:P(@"k.tif") toPath:P(@"k.png") error:NULL];
    };
    problems = Convert(@[@"k.tif"]);
    check(problems.count == 1 && problems[0].kind == TSTIFFProblemInputProtected && IsTIFF(P(@"k.png")), @"the PNG name becomes the input before the check: the TIFF is kept");
    TSTIFFConverter.stageHook = nil;

    // A long name: the temporary file must fit wherever the PNG fits (240 + ".png" = 244 bytes, under 255).
    NSString *longName = [[@"" stringByPaddingToLength:240 withString:@"l" startingAtIndex:0] stringByAppendingPathExtension:@"tif"];
    WriteTIFF(P(longName), @[(__bridge id)a], @[@1], nil);
    problems = Convert(@[longName]);
    check(problems.count == 0 && IsPNG(P([[longName stringByDeletingPathExtension] stringByAppendingPathExtension:@"png"])),
          [NSString stringWithFormat:@"a TIFF whose PNG name is 244 bytes long is converted: %@", Kinds(problems)]);

    // Inputs that cannot be converted: a FIFO (without waiting for a writer), not a TIFF, missing; the others are.
    mkfifo(P(@"fifo.tif").fileSystemRepresentation, 0644);
    [@"not a tiff" writeToFile:P(@"junk.tif") atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    WriteTIFF(P(@"good.tif"), @[(__bridge id)a], @[@1], nil);
    problems = Convert(@[@"fifo.tif", @"junk.tif", @"missing.tif", @"good.tif"]);
    check(problems.count == 3 && problems[0].page == NSNotFound && IsPNG(P(@"good.png")) && ![fm fileExistsAtPath:P(@"junk.png")]
          && [[NSSet setWithArray:@[problems[0].input.lastPathComponent, problems[1].input.lastPathComponent, problems[2].input.lastPathComponent]] isEqualToSet:[NSSet setWithArray:@[@"fifo.tif", @"junk.tif", @"missing.tif"]]],
          [NSString stringWithFormat:@"a FIFO, a file that is not a TIFF and a missing file fail; the good one is converted: %@", Kinds(problems)]);
    NSArray *left = [[fm contentsOfDirectoryAtPath:base error:NULL] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF ENDSWITH '.tmp'"]];
    check(left.count == 0, [NSString stringWithFormat:@"no temporary files are left: %@", left]);

    // The text of the alert: nothing when all is well; one text for all the problems.
    check([TSTIFFConverter reportForProblems:@[]] == nil, @"no problems, no alert");
    report = [TSTIFFConverter reportForProblems:problems];
    check([report componentsSeparatedByString:@"\n"].count == 3 && [report containsString:@"junk.tif"], @"one line for each problem");
    return failures ? 1 : 0;
}}
'''


def run(mutation=None):
    source = (ROOT / SOURCE).read_text(encoding='utf-8')
    if mutation:
        old, new = MUTATIONS[mutation]
        assert source.count(old) == 1, (mutation, source.count(old))
        source = source.replace(old, new)
    with tempfile.TemporaryDirectory(prefix='texshop-tiff-') as temp:
        temp = Path(temp)
        build = temp / 'build'
        build.mkdir()
        (build / 'TSTIFFConverter.m').write_text(source, encoding='utf-8')
        (build / 'TSTIFFConverter.h').write_text((ROOT / 'Sources/Document/TSTIFFConverter.h').read_text(encoding='utf-8'), encoding='utf-8')
        (build / 'probe.m').write_text(PROBE, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-I', str(build), '-framework', 'Foundation', '-framework', 'ImageIO',
                        '-framework', 'CoreGraphics', '-framework', 'Accelerate', str(build / 'probe.m'), str(build / 'TSTIFFConverter.m'),
                        '-o', str(build / 'probe')], check=True)
        work = temp / 'work'
        work.mkdir()
        try:
            ok = subprocess.run([str(build / 'probe'), str(work)], env=dict(os.environ, TMPDIR=str(temp)), timeout=120).returncode == 0
        except subprocess.TimeoutExpired:
            print('FAIL: the conversion did not finish')
            ok = False
        (work / 'locked').exists() and os.chmod(work / 'locked', 0o755)
    ok = check_sources() and ok
    return ok


def check_sources():
    ok = True

    def expect(condition, message):
        nonlocal ok
        print(('PASS: ' if condition else 'FAIL: ') + message)
        ok = ok and condition

    document = (ROOT / 'Sources/Document/TSDocument.m').read_text(encoding='utf-8', errors='replace')
    convert = document[document.index('- (IBAction)convertTiff:(id)sender'):document.index('- (id)topView')]
    expect('/usr/local/bin/convert' not in convert and 'sips' not in convert and 'dispatch_async(TSTIFFConverter.queue' in convert
           and '[[TSAlertQueue sharedQueue] showAlert:alert group:nil];' in convert and 'self' not in convert[convert.index('dispatch_async(TSTIFFConverter.queue'):],
           'Convert TIFF converts on its own serial queue and reports through the queue of alerts, without the window')
    project = (ROOT / 'TeXShop.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
    expect(not (ROOT / 'Resources/Shellscripts/sipswrap').exists() and 'sipswrap' not in project, 'sipswrap and its 4 project entries are gone')
    expect('TSTIFFConverter.m in Sources' in project and 'Accelerate.framework in Frameworks' in project, 'the converter is built and linked with Accelerate')
    return ok


def main():
    if sys.argv[1:] == ['--mutations']:
        missed = []
        for name in MUTATIONS:
            result = subprocess.run([sys.executable, __file__, name], capture_output=True, text=True)
            print(('PASS: detected mutation ' if result.returncode != 0 else 'FAIL: missed mutation ') + name)
            if result.returncode == 0:
                missed.append(name)
        sys.exit(1 if missed else 0)
    ok = run(sys.argv[1] if len(sys.argv) > 1 else None)
    if ok:
        print('PASS: Convert TIFF')
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
