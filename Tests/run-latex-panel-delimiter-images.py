#!/usr/bin/env python3
"""Check the pictures of the bracket keys on the Symbols page of the LaTeX Panel (#100).

The first row of the Symbols page has eight bracket keys (s56 to s63: parentheses, braces, square brackets, angle
brackets, |, \\|, floor and ceiling), each with six pictures: the pair as it is, then v2 to v5 for \\big, \\Big, \\bigg
and \\Bigg, and v6 for \\left ... \\right. The pictures are the PDFs of Resources/Images.xcassets, drawn by Core
Graphics in a bitmap at 1x and at 4x, in the light and the dark appearance; no window is opened. What is checked:
- each pair has an opening half that opens to the right and a closing half that opens to the left (| and \\| the same
  both sides), a little apart, with one stroke across its middle on each side (two for \\|);
- the five sizes grow one after the other, and \\Bigg fits the picture with room above and below;
- the \\left ... \\right picture is two lines of small text, lower than \\Big;
- every picture is drawn in black ink for the light appearance and in white ink for the dark one;
- the former pictures s1 to s10 (the braces, brackets and bars of the former first row) are gone.
--assets reads another catalog, for example one with a picture changed, which must fail."""
from pathlib import Path
import argparse
import subprocess
import sys
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--assets', help='the Images.xcassets folder to check (default: the one of this tree)')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
assets = Path(args.assets) if args.assets else root / 'Resources/Images.xcassets'

program = r'''
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

static int failures = 0;
static void Expect(BOOL ok, NSString *what) {
    if (!ok) { printf("FAIL: %s\n", what.UTF8String); failures++; }
}

typedef struct {
    BOOL drawn;
    CGFloat top, bottom, height, width, across, gap, lightness; // points from the top of the picture
    int strokes, lines;
    CGFloat leftOpens, rightOpens; // > 0: opens to the right; < 0: to the left
    CGFloat leftWidth, rightWidth;
} Ink;

// How a half (columns from x0 to x1) opens: the mean place of its ink in the rows near its ends, against the mean place
// of its ink in the rows near its middle, in points.
static CGFloat Opening(const uint8_t *p, size_t w, long top, long bottom, size_t x0, size_t x1, CGFloat scale) {
    long span = bottom - top + 1, band = MAX(1, span / 5);
    double endSum = 0, endWeight = 0, midSum = 0, midWeight = 0;
    long middle = (top + bottom) / 2;
    for (long y = top; y <= bottom; y++) for (size_t x = x0; x < x1; x++) {
        uint8_t a = p[((size_t)y * w + x) * 4 + 3];
        if (y < top + band || y > bottom - band) { endSum += (double)x * a; endWeight += a; }
        else if (labs(y - middle) <= band / 2) { midSum += (double)x * a; midWeight += a; }
    }
    if (endWeight == 0 || midWeight == 0) return 0;
    return (endSum / endWeight - midSum / midWeight) / scale;
}

static Ink InkOf(NSString *pdf, CGFloat scale) {
    Ink ink = {0};
    ink.lightness = -1;
    CGPDFDocumentRef document = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pdf]);
    if (!document || CGPDFDocumentGetNumberOfPages(document) != 1) { if (document) CGPDFDocumentRelease(document); return ink; }
    CGPDFPageRef page = CGPDFDocumentGetPage(document, 1);
    CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
    size_t w = (size_t)lround(box.size.width * scale), h = (size_t)lround(box.size.height * scale);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedLast);
    CGContextScaleCTM(context, scale, scale);
    CGContextTranslateCTM(context, -box.origin.x, -box.origin.y);
    CGContextDrawPDFPage(context, page);
    const uint8_t *p = CGBitmapContextGetData(context);
    long top = -1, bottom = -1, left = (long)w, right = -1;
    for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) if (p[(y * w + x) * 4 + 3] > 0) {
        if (top < 0) top = (long)y;
        bottom = (long)y; left = MIN(left, (long)x); right = MAX(right, (long)x);
    }
    if (top >= 0) {
        ink.drawn = YES;
        ink.top = top / scale; ink.bottom = (h - 1 - bottom) / scale;
        ink.height = (bottom - top + 1) / scale; ink.width = (right - left + 1) / scale;
        size_t middle = (size_t)(top + bottom) / 2, across = 0;
        BOOL inside = NO;
        for (size_t x = 0; x < w; x++) {
            uint8_t a = p[(middle * w + x) * 4 + 3];
            across += a;
            if (a >= 128 && !inside) ink.strokes++;
            inside = a >= 128;
        }
        ink.across = across / 255.0 / scale;
        double graySum = 0; long grayCount = 0;
        for (size_t i = 0; i < w * h; i++) {
            uint8_t a = p[i * 4 + 3];
            if (a < 128) continue;
            graySum += (p[i * 4] + p[i * 4 + 1] + p[i * 4 + 2]) / 3.0 / a;
            grayCount++;
        }
        if (grayCount) ink.lightness = graySum / grayCount;
        // The columns with ink: the widest empty run between them parts the two halves.
        long gapStart = -1, bestStart = -1, bestLength = 0;
        for (long x = left; x <= right + 1; x++) {
            BOOL any = NO;
            if (x <= right) for (long y = top; y <= bottom; y++) if (p[((size_t)y * w + (size_t)x) * 4 + 3] > 0) { any = YES; break; }
            if (!any && gapStart < 0) gapStart = x;
            if (any && gapStart >= 0) { if (x - gapStart > bestLength) { bestLength = x - gapStart; bestStart = gapStart; } gapStart = -1; }
        }
        ink.gap = bestLength / scale;
        if (bestStart >= 0) {
            ink.leftOpens = Opening(p, w, top, bottom, (size_t)left, (size_t)bestStart, scale);
            ink.rightOpens = Opening(p, w, top, bottom, (size_t)(bestStart + bestLength), (size_t)right + 1, scale);
            ink.leftWidth = (bestStart - left) / scale;
            ink.rightWidth = (right + 1 - bestStart - bestLength) / scale;
        }
        // Lines of text: runs of rows with ink.
        BOOL inLine = NO;
        for (long y = top; y <= bottom + 1; y++) {
            BOOL any = NO;
            if (y <= bottom) for (size_t x = 0; x < w; x++) if (p[((size_t)y * w + x) * 4 + 3] > 0) { any = YES; break; }
            if (any && !inLine) ink.lines++;
            inLine = any;
        }
    }
    CGContextRelease(context); CGColorSpaceRelease(space); CGPDFDocumentRelease(document);
    return ink;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *assets = @(argv[1]);
        NSArray<NSString *> *keys = @[@"( )", @"\\{ \\}", @"[ ]", @"\\langle \\rangle", @"| |", @"\\| \\|", @"\\lfloor \\rfloor", @"\\lceil \\rceil"];
        NSArray<NSString *> *sizes = @[@"as it is", @"\\big", @"\\Big", @"\\bigg", @"\\Bigg"];
        int checked = 0;
        for (int i = 1; i <= 10; i++)
            Expect(![NSFileManager.defaultManager fileExistsAtPath:[NSString stringWithFormat:@"%@/s%d.imageset", assets, i]],
                   [NSString stringWithFormat:@"the former picture s%d is gone", i]);
        for (NSString *mode in @[@"light", @"dark"])
        for (NSNumber *scaleNumber in @[@1, @4]) {
            CGFloat scale = scaleNumber.doubleValue, pixel = 1 / scale;
            BOOL dark = [mode isEqual:@"dark"];
            for (NSUInteger k = 0; k < keys.count; k++) {
                NSString *(^name)(NSString *) = ^NSString *(NSString *what) { return [NSString stringWithFormat:@"%@: %@ (%@, %gx)", keys[k], what, mode, scale]; };
                Ink (^ink)(NSString *) = ^Ink(NSString *set) {
                    NSString *file = dark ? [set stringByAppendingString:@"-dark"] : set;
                    return InkOf([NSString stringWithFormat:@"%@/%@.imageset/%@.pdf", assets, set, file], scale);
                };
                BOOL symmetric = k == 4 || k == 5;
                CGFloat last = 0;
                NSMutableArray *heights = [NSMutableArray array];
                BOOL grows = YES;
                Ink Big = {0};
                for (NSUInteger s = 0; s < 5; s++) {
                    NSString *set = s == 0 ? [NSString stringWithFormat:@"s%lu", (unsigned long)(56 + k)] : [NSString stringWithFormat:@"s%luv%lu", (unsigned long)(56 + k), (unsigned long)(s + 1)];
                    Ink pair = ink(set);
                    checked++;
                    if (s == 2) Big = pair;
                    Expect(pair.drawn && pair.width <= 30 && pair.top >= 0.5 && pair.bottom >= 0.5, name([NSString stringWithFormat:@"%@ (%@) is drawn inside the picture (%.2f pt wide, %.2f above, %.2f below)", sizes[s], set, pair.width, pair.top, pair.bottom]));
                    Expect(pair.gap >= 1, name([NSString stringWithFormat:@"%@: the halves are apart (%.2f pt)", sizes[s], pair.gap]));
                    if (symmetric)
                        Expect(fabs(pair.leftOpens) <= 2 * pixel && fabs(pair.rightOpens) <= 2 * pixel && fabs(pair.leftWidth - pair.rightWidth) <= 2 * pixel,
                               name([NSString stringWithFormat:@"%@: both halves are the same upright strokes (%.2f, %.2f; %.2f, %.2f pt wide)", sizes[s], pair.leftOpens, pair.rightOpens, pair.leftWidth, pair.rightWidth]));
                    else
                        Expect(pair.leftOpens > 0.15 && pair.rightOpens < -0.15,
                               name([NSString stringWithFormat:@"%@: the opening half opens to the right and the closing one to the left (%.2f, %.2f)", sizes[s], pair.leftOpens, pair.rightOpens]));
                    // At 1x a stroke covers less than a pixel, so strokes and ink are judged at 4x only.
                    if (scale > 1) {
                        int strokes = k == 5 ? 4 : 2;
                        Expect(pair.strokes == strokes, name([NSString stringWithFormat:@"%@: %d strokes across the middle (%d)", sizes[s], strokes, pair.strokes]));
                        Expect(pair.across >= 0.6, name([NSString stringWithFormat:@"%@: no hairlines (%.2f pt of ink across)", sizes[s], pair.across]));
                        Expect(pair.lightness >= 0 && (dark ? pair.lightness > 0.75 : pair.lightness < 0.25),
                               name([NSString stringWithFormat:@"%@: drawn in %@ ink (%.2f)", sizes[s], dark ? @"white" : @"black", pair.lightness]));
                    }
                    grows = grows && pair.height > last + pixel;
                    last = pair.height;
                    [heights addObject:[NSString stringWithFormat:@"%.2f", pair.height]];
                }
                Expect(grows && last <= 36, name([NSString stringWithFormat:@"the five sizes grow one after the other and \\Bigg fits (%@ pt)", [heights componentsJoinedByString:@", "]]));
                NSString *set = [NSString stringWithFormat:@"s%luv6", (unsigned long)(56 + k)];
                Ink words = ink(set);
                checked++;
                Expect(words.drawn && words.lines == 2 && words.width <= 30 && words.height < Big.height && words.top >= 0.5 && words.bottom >= 0.5,
                       name([NSString stringWithFormat:@"\\left ... \\right (%@) is two lines of small text (%d lines, %.2f x %.2f pt)", set, words.lines, words.width, words.height]));
                if (scale > 1)
                    Expect(words.lightness >= 0 && (dark ? words.lightness > 0.75 : words.lightness < 0.25),
                           name([NSString stringWithFormat:@"\\left ... \\right: drawn in %@ ink (%.2f)", dark ? @"white" : @"black", words.lightness]));
            }
        }
        if (!failures)
            printf("PASS: %d pictures of the 8 bracket keys of the LaTeX Panel open the right way, are apart, grow by size and fit, with \\left ... \\right as two lines, in black and in white; s1-s10 are gone\n", checked);
    }
    return failures ? 1 : 0;
}
'''

with tempfile.TemporaryDirectory(prefix='texshop-delimiter-images-') as tmp:
    source = Path(tmp) / 'DelimiterImages.m'
    binary = Path(tmp) / 'DelimiterImages'
    source.write_text(program)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Foundation', '-framework', 'CoreGraphics',
                    str(source), '-o', str(binary)], check=True)
    result = subprocess.run([str(binary), str(assets)], capture_output=True, text=True, timeout=120)
    print(result.stdout, end='')
    if result.returncode and not result.stdout.strip():
        print(result.stderr[-3000:], file=sys.stderr)
    sys.exit(result.returncode)
