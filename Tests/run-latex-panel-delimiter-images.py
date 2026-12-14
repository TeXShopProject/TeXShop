#!/usr/bin/env python3
"""Check the pictures of the delimiters on the Symbols page of the LaTeX Panel (#100).

The pictures are the PDFs of Resources/Images.xcassets, drawn by Core Graphics in a bitmap at 1x and
at 4x, in the light and the dark appearance; no window is opened. What is checked:
- [ and ] (s7, s8, inserting \\left[ and \\right]) are taller than \\propto (s23), as they are in a document,
  and as tall as | and \\| (s9, s10);
- [ and ] have serifs wide enough to tell them from |, and none of the four is a hairline;
- [ opens to the right and ] to the left, and | has one stroke and \\| two;
- the four are drawn in black ink for the light appearance and in white ink for the dark one;
- \\{, \\big\\{, \\Big\\{, \\bigg\\{ and \\Bigg\\{ (s1 to s5) still grow one after the other and fit the picture.
--assets reads another catalog, for example the pictures from before this check, which must fail."""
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
    printf("%s: %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

typedef struct { CGFloat height, width, stem; int strokes; int serifs; CGFloat lightness; } Ink;

// The ink of a picture drawn at scale: its height and width, and the weight of ink across its middle line, in points;
// the number of strokes that cross the middle line; and the side the top line reaches past the stem to
// (1 to the right, as the serif of [, -1 to the left, as that of ], 0 neither).
static Ink InkOf(NSString *pdf, CGFloat scale) {
    Ink ink = {0, 0, 0, 0, 0, -1};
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
    const uint8_t *pixels = CGBitmapContextGetData(context);
    // Every pixel with some ink counts for the height and the width; across the middle line the ink is added up,
    // so that a stroke weighs the same wherever it falls on the pixels.
    long top = -1, bottom = -1, left = (long)w, right = -1;
    for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) if (pixels[(y * w + x) * 4 + 3] > 0) {
        if (top < 0) top = (long)y;
        bottom = (long)y; left = MIN(left, (long)x); right = MAX(right, (long)x);
    }
    if (top >= 0) {
        size_t middle = (size_t)(top + bottom) / 2, across = 0;
        for (size_t x = 0; x < w; x++) across += pixels[(middle * w + x) * 4 + 3];
        ink = (Ink){(bottom - top + 1) / scale, (right - left + 1) / scale, across / 255.0 / scale, 0, 0, -1};
        // The color of the ink: the mean of the unpremultiplied gray of its clearly inked pixels, 0 black, 1 white.
        double graySum = 0; long grayCount = 0;
        for (size_t i = 0; i < w * h; i++) {
            uint8_t a = pixels[i * 4 + 3];
            if (a < 128) continue;
            graySum += (pixels[i * 4] + pixels[i * 4 + 1] + pixels[i * 4 + 2]) / 3.0 / a;
            grayCount++;
        }
        if (grayCount) ink.lightness = graySum / grayCount;
        // Strokes: runs of clearly inked pixels across the middle line.
        BOOL inside = NO;
        double stemSum = 0, stemWeight = 0;
        for (size_t x = 0; x < w; x++) {
            uint8_t a = pixels[(middle * w + x) * 4 + 3];
            if (a >= 128 && !inside) ink.strokes++;
            inside = a >= 128;
            stemSum += (double)x * a; stemWeight += a;
        }
        // The serif: where the ink of the top line lies against the middle of the stems.
        double topSum = 0, topWeight = 0;
        for (size_t x = 0; x < w; x++) { uint8_t a = pixels[((size_t)top * w + x) * 4 + 3]; topSum += (double)x * a; topWeight += a; }
        if (stemWeight > 0 && topWeight > 0) {
            double shift = topSum / topWeight - stemSum / stemWeight;
            ink.serifs = shift > 0.5 * scale ? 1 : (shift < -0.5 * scale ? -1 : 0);
        }
    }
    CGContextRelease(context); CGColorSpaceRelease(space); CGPDFDocumentRelease(document);
    return ink;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *assets = @(argv[1]);
        for (NSString *mode in @[@"light", @"dark"])
        for (NSNumber *scaleNumber in @[@1, @4]) {
            CGFloat scale = scaleNumber.doubleValue;
            NSString *(^name)(NSString *) = ^NSString *(NSString *what) { return [NSString stringWithFormat:@"%@ (%@, %gx)", what, mode, scale]; };
            Ink (^ink)(NSString *) = ^Ink(NSString *set) {
                NSString *file = [mode isEqual:@"light"] ? set : [set stringByAppendingString:@"-dark"];
                return InkOf([NSString stringWithFormat:@"%@/%@.imageset/%@.pdf", assets, set, file], scale);
            };
            Ink open = ink(@"s7"), close = ink(@"s8"), bar = ink(@"s9"), bars = ink(@"s10"), propto = ink(@"s23");
            // Lengths may differ by the pixel of a stroke's edge: at 1x a pixel is a point.
            CGFloat pixel = 1 / scale;
            Expect(open.height >= 1.6 * propto.height && close.height >= 1.6 * propto.height,
                   name([NSString stringWithFormat:@"[ and ] are taller than \\propto, as in a document ([ %.2f, ] %.2f, \\propto %.2f pt)", open.height, close.height, propto.height]));
            Expect(fabs(open.height - bar.height) <= 2 * pixel && fabs(close.height - bar.height) <= 2 * pixel && fabs(bars.height - bar.height) <= 2 * pixel,
                   name([NSString stringWithFormat:@"[, ], | and \\| are of one height (%.2f, %.2f, %.2f, %.2f pt)", open.height, close.height, bar.height, bars.height]));
            Expect(open.width >= 2.5 && close.width >= 2.5 && open.width >= bar.width + 1.5 && close.width >= bar.width + 1.5,
                   name([NSString stringWithFormat:@"[ and ] have serifs that tell them from | ([ %.2f, ] %.2f, | %.2f pt wide)", open.width, close.width, bar.width]));
            Expect(open.serifs == 1 && close.serifs == -1,
                   name([NSString stringWithFormat:@"[ opens to the right and ] to the left (serifs %d, %d)", open.serifs, close.serifs]));
            // At 1x a stroke covers less than a pixel, so the strokes are counted at 4x only.
            if (scale > 1) Expect(open.strokes == 1 && close.strokes == 1 && bar.strokes == 1 && bars.strokes == 2,
                   name([NSString stringWithFormat:@"[, ] and | have one stroke and \\| two (%d, %d, %d, %d)", open.strokes, close.strokes, bar.strokes, bars.strokes]));
            BOOL dark = [mode isEqual:@"dark"];
            BOOL inked = YES;
            for (NSValue *each in @[[NSValue valueWithBytes:&open objCType:@encode(Ink)], [NSValue valueWithBytes:&close objCType:@encode(Ink)],
                                    [NSValue valueWithBytes:&bar objCType:@encode(Ink)], [NSValue valueWithBytes:&bars objCType:@encode(Ink)]]) {
                Ink one; [each getValue:&one];
                inked = inked && one.lightness >= 0 && (dark ? one.lightness > 0.75 : one.lightness < 0.25);
            }
            if (scale > 1) Expect(inked, name([NSString stringWithFormat:@"[, ], | and \\| are drawn in %@ ink (%.2f, %.2f, %.2f, %.2f)", dark ? @"white" : @"black", open.lightness, close.lightness, bar.lightness, bars.lightness]));
            Expect(open.stem >= 0.7 && close.stem >= 0.7 && bar.stem >= 0.7,
                   name([NSString stringWithFormat:@"the strokes of [, ] and | are no hairlines (%.2f, %.2f, %.2f pt)", open.stem, close.stem, bar.stem]));
            CGFloat last = 0;
            BOOL grows = YES;
            NSMutableArray *heights = [NSMutableArray array];
            for (NSString *set in @[@"s1", @"s2", @"s3", @"s4", @"s5"]) {
                Ink brace = ink(set);
                grows = grows && brace.height > last + pixel;
                last = brace.height;
                [heights addObject:[NSString stringWithFormat:@"%.2f", brace.height]];
            }
            Expect(grows && last <= 37, name([NSString stringWithFormat:@"\\{ to \\Bigg\\{ grow one after the other and fit (%@ pt)", [heights componentsJoinedByString:@", "]]));
        }
        printf("%s\n", failures ? "FAILED" : "ALL PASSED");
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
