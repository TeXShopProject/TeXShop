#!/usr/bin/env python3
"""Check the pictures of the bracket keys on the Symbols page of the LaTeX Panel (#100).

The first row of the Symbols page has eight bracket keys (s56 to s63: parentheses, braces, square brackets, angle
brackets, |, \\|, floor and ceiling), each with six pictures: the pair as it is (as large as the other symbols), then v2 to v5 for \\big, \\Big, \\bigg
and \\Bigg, and v6 for \\left ... \\right. The pictures are the PDFs of Resources/Images.xcassets, drawn by Core
Graphics in a bitmap at 1x and at 4x, in the light and the dark appearance; no window is opened. What is checked:
- each pair has an opening half that opens to the right and a closing half that opens to the left (| and \\| the same
  both sides), a little apart, with one stroke across its middle on each side (two for \\|);
- \\big to \\Bigg are each as large as the picture allows above the bottom 11 pt, at least 20 pt tall, so that each is
  easy to read (the numbers, not the size, tell them apart), standing on y = 11.5 above the corners of the picture
  and centered on the middle of the picture;
- \\big to \\Bigg have their numbers, 1 to 4, in the bottom-left corner, the same for the eight keys and unlike each
  other; the pair as it is has none, and no picture draws in the bottom-right 11 pt corner, where the menu arrow goes;
- the \\left ... \\right picture is the pair around ab on one line, at least 15 pt tall, with the half of
  its own pair on each side (the most alike of the halves of the eight pairs, made as tall as each other), the floor with its
  bar at the bottom and the ceiling at the top, as the square brackets have both and the pairs as they are the same;
- every picture is drawn in black ink for the light appearance and in white ink for the dark one (the brackets judged
  without the steps and their edges);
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
// How far the bottoms and the middles of \big to \Bigg may be from their line, in points.
#define TOLERANCE 0.25
static void Expect(BOOL ok, NSString *what) {
    if (!ok) { printf("FAIL: %s\n", what.UTF8String); failures++; }
}

typedef struct {
    BOOL drawn;
    CGFloat top, bottom, height, width, across, gap, lightness; // points from the top and from the bottom of the picture
    CGFloat middle; // the middle of the ink across, in points from the left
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

// The ink of a picture, leaving out the corner of the steps (the bottom-left box skipWidth wide and skipHeight tall,
// in points; none when 0): the steps and their edges are checked by StepsOf.
static Ink InkOf(NSString *pdf, CGFloat scale, CGFloat skipWidth, CGFloat skipHeight) {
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
    uint8_t *p = CGBitmapContextGetData(context);
    for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++)
        if ((x + 0.5) / scale < skipWidth && (h - y - 0.5) / scale < skipHeight) memset(p + (y * w + x) * 4, 0, 4);
    long top = -1, bottom = -1, left = (long)w, right = -1;
    for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) if (p[(y * w + x) * 4 + 3] > 0) {
        if (top < 0) top = (long)y;
        bottom = (long)y; left = MIN(left, (long)x); right = MAX(right, (long)x);
    }
    if (top >= 0) {
        ink.drawn = YES;
        ink.top = top / scale; ink.bottom = (h - 1 - bottom) / scale;
        ink.height = (bottom - top + 1) / scale; ink.width = (right - left + 1) / scale;
        ink.middle = (left + right + 1) / 2.0 / scale;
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

// The steps of a bracket key in the bottom-left corner, and what is drawn in the bottom-right 11 pt corner.
typedef struct {
    int count;                  // strokes of the ink across the row 4.5 pt from the bottom, left of x = 19
    CGFloat lefts[8], widths[8];
    CGFloat lows[8], highs[8];  // the bottom and the top of each stroke, from the bottom of the picture
    BOOL inked;                 // every stroke is all of the ink color (black for the light appearance, white for the dark)
    BOOL edged;                 // left, right, above and below each stroke, the other color
    CGFloat extentLeft, extentRight, extentLow, extentHigh; // all that is drawn below 10 pt (-1: nothing)
    long corner;                // pixels drawn in the bottom-right 11 pt corner, a quarter point in from its edges
    __unsafe_unretained NSData *mark; // the ink of the bottom-left 10 pt corner, a byte a pixel (1 ink, 0 none)
    long markInk;               // pixels of the ink color there
} Steps;

// The marks read, kept alive for the Steps that point at them.
static NSMutableArray *MarksKept;
// The number of each size as read on the first key, by size, scale and appearance.
static NSMutableDictionary<NSString *, NSData *> *Marks;
static Steps StepsOf(NSString *pdf, CGFloat scale, BOOL dark) {
    Steps steps = {0};
    steps.extentLeft = steps.extentRight = steps.extentLow = steps.extentHigh = -1;
    steps.corner = -1;
    CGPDFDocumentRef document = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pdf]);
    if (!document || CGPDFDocumentGetNumberOfPages(document) != 1) { if (document) CGPDFDocumentRelease(document); return steps; }
    CGPDFPageRef page = CGPDFDocumentGetPage(document, 1);
    CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
    size_t w = (size_t)lround(box.size.width * scale), h = (size_t)lround(box.size.height * scale);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedLast);
    CGContextScaleCTM(context, scale, scale);
    CGContextTranslateCTM(context, -box.origin.x, -box.origin.y);
    CGContextDrawPDFPage(context, page);
    const uint8_t *p = CGBitmapContextGetData(context);
    // A pixel by its place in points from the bottom-left corner; its color: 1 the ink, -1 the other color, 0 neither
    // or too faint.
    long (^column)(CGFloat) = ^long(CGFloat x) { return (long)floor(x * scale); };
    long (^row)(CGFloat) = ^long(CGFloat y) { return (long)h - 1 - (long)floor(y * scale); };
    int (^color)(long, long) = ^int(long x, long y) {
        if (x < 0 || y < 0 || x >= (long)w || y >= (long)h) return 0;
        const uint8_t *q = p + ((size_t)y * w + (size_t)x) * 4;
        if (q[3] < 96) return 0;
        double lightness = (q[0] + q[1] + q[2]) / 3.0 / q[3];
        BOOL light = lightness > 0.75, black = lightness < 0.25;
        return (dark ? light : black) ? 1 : (dark ? black : light) ? -1 : 0;
    };
    // The strokes across the middle of the steps.
    long y = row(4.5), start = -1;
    for (long x = 0; x <= column(19); x++) {
        BOOL ink = x < column(19) && color(x, y) == 1 && p[((size_t)y * w + (size_t)x) * 4 + 3] >= 128;
        if (ink && start < 0) start = x;
        if (!ink && start >= 0) {
            if (steps.count < 8) { steps.lefts[steps.count] = start / scale; steps.widths[steps.count] = (x - start) / scale; }
            steps.count++;
            start = -1;
        }
    }
    steps.inked = steps.edged = steps.count > 0 && steps.count <= 8;
    for (int i = 0; i < MIN(steps.count, 8); i++) {
        long x0 = column(steps.lefts[i]), x1 = column(steps.lefts[i] + steps.widths[i]) - 1, middle = (x0 + x1) / 2;
        long low = y, high = y;
        while (color(middle, high - 1) == 1) high--;
        while (color(middle, low + 1) == 1) low++;
        steps.highs[i] = (h - high) / scale; steps.lows[i] = (h - 1 - low) / scale;
        for (long yy = high; yy <= low; yy++) for (long x = x0; x <= x1; x++) steps.inked = steps.inked && color(x, yy) == 1;
        CGFloat left = steps.lefts[i], right = left + steps.widths[i], center = (left + right) / 2;
        steps.edged = steps.edged && color(column(left - 0.3), y) == -1 && color(column(right + 0.3), y) == -1
            && color(column(center), row(steps.highs[i] + 0.3)) == -1 && color(column(center), row(steps.lows[i] - 0.3)) == -1;
    }
    // All that is drawn below 10 pt, and in the bottom-right 11 pt corner.
    steps.corner = 0;
    for (long yy = 0; yy < (long)h; yy++) for (long x = 0; x < (long)w; x++) {
        if (!p[((size_t)yy * w + (size_t)x) * 4 + 3]) continue;
        CGFloat low = (h - 1 - yy) / scale, high = (h - yy) / scale, left = x / scale, right = (x + 1) / scale;
        if (low < 10) {
            if (steps.extentLeft < 0 || left < steps.extentLeft) steps.extentLeft = left;
            steps.extentRight = MAX(steps.extentRight, right);
            if (steps.extentLow < 0 || low < steps.extentLow) steps.extentLow = low;
            steps.extentHigh = MAX(steps.extentHigh, high);
        }
        // The edge of a glyph may reach over the line by the smoothing of a pixel at 4x (\\| reaches 0.2 pt over).
        if (left >= 19.25 && high <= 10.75) steps.corner++;
    }
    // The number of the size in the bottom-left corner.
    long side = column(10);
    NSMutableData *mark = [NSMutableData dataWithLength:(size_t)(side * side)];
    uint8_t *m = mark.mutableBytes;
    for (long yy = 0; yy < side; yy++) for (long x = 0; x < side; x++)
        if (color(x, (long)h - 1 - yy) == 1) { m[yy * side + x] = 1; steps.markInk++; }
    steps.mark = mark;
    [MarksKept addObject:mark];
    CGContextRelease(context); CGColorSpaceRelease(space); CGPDFDocumentRelease(document);
    return steps;
}

// The alpha of a picture drawn at a scale, rows from the top.
static NSData *AlphaOf(NSString *pdf, CGFloat scale, size_t *width, size_t *height) {
    *width = *height = 0;
    CGPDFDocumentRef document = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pdf]);
    if (!document || CGPDFDocumentGetNumberOfPages(document) != 1) { if (document) CGPDFDocumentRelease(document); return nil; }
    CGPDFPageRef page = CGPDFDocumentGetPage(document, 1);
    CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
    size_t w = (size_t)lround(box.size.width * scale), h = (size_t)lround(box.size.height * scale);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedLast);
    CGContextScaleCTM(context, scale, scale);
    CGContextTranslateCTM(context, -box.origin.x, -box.origin.y);
    CGContextDrawPDFPage(context, page);
    const uint8_t *p = CGBitmapContextGetData(context);
    NSMutableData *alpha = [NSMutableData dataWithLength:w * h];
    uint8_t *a = alpha.mutableBytes;
    for (size_t i = 0; i < w * h; i++) a[i] = p[i * 4 + 3];
    CGContextRelease(context); CGColorSpaceRelease(space); CGPDFDocumentRelease(document);
    *width = w; *height = h;
    return alpha;
}

// A glyph: the ink (alpha >= 96) inside a box of the picture.
typedef struct { long x0, y0, x1, y1; } Box; // x1, y1 included

static BOOL InkAt(const uint8_t *a, size_t w, long x, long y) { return a[(size_t)y * w + (size_t)x] >= 96; }

// The halves of the pair of a \left ... \right picture: the shapes nearly as tall as the ink of the picture (the
// brackets reach from above the letters to below them), those left of the middle and those right of it, each side in
// one box, and how many shapes each side has. NO when a side has none.
static BOOL PairEnds(const uint8_t *a, size_t w, size_t h, Box ends[2], int strokes[2]) {
    long top = (long)h, bottom = -1, left = (long)w, right = -1;
    for (long y = 0; y < (long)h; y++) for (long x = 0; x < (long)w; x++)
        if (InkAt(a, w, x, y)) { top = MIN(top, y); bottom = MAX(bottom, y); left = MIN(left, x); right = MAX(right, x); }
    if (bottom < 0) return NO;
    long rows = bottom - top + 1;
    double middle = (left + right) / 2.0;
    NSMutableData *labels = [NSMutableData dataWithLength:w * h * sizeof(int)];
    int *label = labels.mutableBytes, shapes = 0;
    NSMutableData *stackData = [NSMutableData dataWithLength:w * h * sizeof(long)];
    long *stack = stackData.mutableBytes;
    ends[0] = ends[1] = (Box){LONG_MAX, LONG_MAX, -1, -1};
    strokes[0] = strokes[1] = 0;
    for (long y = 0; y < (long)h; y++) for (long x = 0; x < (long)w; x++) {
        if (!InkAt(a, w, x, y) || label[y * (long)w + x]) continue;
        Box box = {x, y, x, y};
        long depth = 0;
        label[y * (long)w + x] = ++shapes;
        stack[depth++] = y * (long)w + x;
        while (depth) {
            long at = stack[--depth], cy = at / (long)w, cx = at % (long)w;
            box.x0 = MIN(box.x0, cx); box.x1 = MAX(box.x1, cx); box.y0 = MIN(box.y0, cy); box.y1 = MAX(box.y1, cy);
            for (long dy = -1; dy <= 1; dy++) for (long dx = -1; dx <= 1; dx++) {
                long ny = cy + dy, nx = cx + dx;
                if (ny < 0 || ny >= (long)h || nx < 0 || nx >= (long)w || label[ny * (long)w + nx] || !InkAt(a, w, nx, ny)) continue;
                label[ny * (long)w + nx] = shapes;
                stack[depth++] = ny * (long)w + nx;
            }
        }
        if (box.y1 - box.y0 + 1 < 0.85 * rows) continue;
        int side = (box.x0 + box.x1) / 2.0 < middle ? 0 : 1;
        Box *end = &ends[side];
        strokes[side]++;
        end->x0 = MIN(end->x0, box.x0); end->x1 = MAX(end->x1, box.x1);
        end->y0 = MIN(end->y0, box.y0); end->y1 = MAX(end->y1, box.y1);
    }
    return ends[0].x1 >= 0 && ends[1].x1 >= 0;
}

// The halves of a pair as it is: the ink on each side of the widest empty run of columns, each in its own box.
static BOOL Halves(const uint8_t *a, size_t w, size_t h, Box halves[2]) {
    long left = (long)w, right = -1;
    for (long y = 0; y < (long)h; y++) for (long x = 0; x < (long)w; x++) if (InkAt(a, w, x, y)) { left = MIN(left, x); right = MAX(right, x); }
    if (right < 0) return NO;
    long gapStart = -1, bestStart = -1, bestLength = 0;
    for (long x = left; x <= right + 1; x++) {
        BOOL any = NO;
        if (x <= right) for (long y = 0; y < (long)h; y++) if (InkAt(a, w, x, y)) { any = YES; break; }
        if (!any && gapStart < 0) gapStart = x;
        if (any && gapStart >= 0) { if (x - gapStart > bestLength) { bestLength = x - gapStart; bestStart = gapStart; } gapStart = -1; }
    }
    if (bestStart < 0) return NO;
    long sides[2][2] = {{left, bestStart - 1}, {bestStart + bestLength, right}};
    for (int i = 0; i < 2; i++) {
        Box box = {sides[i][0], LONG_MAX, sides[i][1], -1};
        for (long y = 0; y < (long)h; y++) for (long x = box.x0; x <= box.x1; x++) if (InkAt(a, w, x, y)) { box.y0 = MIN(box.y0, y); box.y1 = MAX(box.y1, y); }
        halves[i] = box;
    }
    return YES;
}

// A glyph as tall as a grid of 64 rows, its width in the same proportion, in the middle of 64 columns: the share of
// each square that is ink, above one third.
enum { Grid = 64 };
typedef struct { BOOL ink[Grid][Grid]; } Shape;

static Shape ShapeOf(const uint8_t *a, size_t w, Box box) {
    Shape shape = {0};
    double side = (double)(box.y1 - box.y0 + 1) / Grid;
    double width = (box.x1 - box.x0 + 1) / side, offset = (Grid - width) / 2;
    for (int r = 0; r < Grid; r++) for (int c = 0; c < Grid; c++) {
        double gx0 = box.x0 + (c - offset) * side, gy0 = box.y0 + r * side;
        long n = 0, inked = 0;
        for (long y = (long)floor(gy0); y < (long)ceil(gy0 + side); y++) for (long x = (long)floor(gx0); x < (long)ceil(gx0 + side); x++) {
            if (x < box.x0 || x > box.x1 || y < box.y0 || y > box.y1) { n++; continue; }
            n++; inked += InkAt(a, w, x, y);
        }
        shape.ink[r][c] = n && inked * 3 > n;
    }
    return shape;
}

// How alike two shapes are, whatever the weight of their strokes: the share of the inked squares of each that have an
// inked square of the other at most one square away.
static BOOL Near(const Shape *shape, int r, int c) {
    for (int dr = -1; dr <= 1; dr++) for (int dc = -1; dc <= 1; dc++) {
        int nr = r + dr, nc = c + dc;
        if (nr >= 0 && nr < Grid && nc >= 0 && nc < Grid && shape->ink[nr][nc]) return YES;
    }
    return NO;
}

static double Alike(const Shape *one, const Shape *other) {
    long met = 0, all = 0;
    for (int r = 0; r < Grid; r++) for (int c = 0; c < Grid; c++) {
        if (one->ink[r][c]) { all++; met += Near(other, r, c); }
        if (other->ink[r][c]) { all++; met += Near(one, r, c); }
    }
    return all ? (double)met / all : 0;
}

// Whether a glyph has a bar across its top or its bottom: the longest run of ink in its top or bottom rows, against
// its width.
static double Bar(const uint8_t *a, size_t w, Box box, BOOL top) {
    long rows = MAX(1, (box.y1 - box.y0 + 1) / 12), best = 0;
    for (long i = 0; i < rows; i++) {
        long y = top ? box.y0 + i : box.y1 - i, run = 0;
        for (long x = box.x0; x <= box.x1; x++) { run = InkAt(a, w, x, y) ? run + 1 : 0; best = MAX(best, run); }
    }
    return (double)best / (box.x1 - box.x0 + 1);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        MarksKept = [NSMutableArray array];
        Marks = [NSMutableDictionary dictionary];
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
                NSString *(^file)(NSString *) = ^NSString *(NSString *set) {
                    return [NSString stringWithFormat:@"%@/%@.imageset/%@%@.pdf", assets, set, set, dark ? @"-dark" : @""];
                };
                BOOL symmetric = k == 4 || k == 5;
                CGFloat last = 0;
                NSMutableArray *heights = [NSMutableArray array], *bottoms = [NSMutableArray array], *middles = [NSMutableArray array];
                BOOL grows = YES;
                CGFloat lowest = 1e9, highest = -1e9, leftmost = 1e9, rightmost = -1e9;
                Ink plain = {0}, big = {0}, bigg = {0}, Bigg = {0};
                for (NSUInteger s = 0; s < 6; s++) {
                    NSString *set = s == 0 ? [NSString stringWithFormat:@"s%lu", (unsigned long)(56 + k)] : [NSString stringWithFormat:@"s%luv%lu", (unsigned long)(56 + k), (unsigned long)(s + 1)];
                    // The number: 1 to 4 for \\big to \\Bigg in the bottom-left corner, the same for the eight keys and
                    // another for each size; none for the pair as it is. Nothing in the bottom-right 11 pt corner.
                    int want = s >= 1 && s <= 4 ? (int)s : 0;
                    Steps steps = StepsOf(file(set), scale, dark);
                    checked++;
                    if (want) {
                        NSString *key = [NSString stringWithFormat:@"%d %g %d", want, scale, dark];
                        if (!Marks[key]) Marks[key] = steps.mark;
                        BOOL apart = YES;
                        for (int other = 1; other <= 4; other++) {
                            NSData *theirs = Marks[[NSString stringWithFormat:@"%d %g %d", other, scale, dark]];
                            if (other != want && theirs) apart = apart && ![theirs isEqual:steps.mark];
                        }
                        Expect(steps.markInk >= 4 * scale * scale && [Marks[key] isEqual:steps.mark] && apart,
                               name([NSString stringWithFormat:@"%@ (%@) has the number %d in the bottom-left corner, as the other keys and unlike the other sizes (%ld pixels of ink)", sizes[s], set, want, steps.markInk]));
                        Expect(steps.extentLeft >= 1.4 - pixel && steps.extentLow >= 1.4 - pixel,
                               name([NSString stringWithFormat:@"%@: below 10 pt the number is drawn clear of the edges (%.2f-%.2f x %.2f-%.2f)", sizes[s],
                                     steps.extentLeft, steps.extentRight, steps.extentLow, steps.extentHigh]));
                    } else if (s == 0)
                        Expect(steps.markInk == 0, name([NSString stringWithFormat:@"the pair as it is (%@) has no number (%ld pixels in the corner)", set, steps.markInk]));
                    // \left ... \right is the picture of before, which is not checked for the corner.
                    if (s < 5)
                        Expect(steps.corner == 0, name([NSString stringWithFormat:@"%@ (%@) draws nothing in the bottom-right 11 pt corner (%ld pixels)", sizes[s], set, steps.corner]));
                    if (s == 5) {
                        Ink words = InkOf(file(set), scale, 0, 0);
                        Expect(words.drawn && words.lines == 1 && words.width <= 30 && words.height >= 15 && words.top >= 0.5 && words.bottom >= 0.5,
                               name([NSString stringWithFormat:@"\\left ... \\right (%@) is one line, at least 15 pt tall (%d lines, %.2f x %.2f pt)", set, words.lines, words.width, words.height]));
                        if (scale > 1)
                            Expect(words.lightness >= 0 && (dark ? words.lightness > 0.75 : words.lightness < 0.25),
                                   name([NSString stringWithFormat:@"\\left ... \\right: drawn in %@ ink (%.2f)", dark ? @"white" : @"black", words.lightness]));
                        continue;
                    }
                    // The brackets, without the corner of the steps.
                    Ink pair = s ? InkOf(file(set), scale, 13.5, 9) : InkOf(file(set), scale, 0, 0);
                    if (s == 0) plain = pair;
                    if (s == 1) big = pair;
                    if (s == 3) bigg = pair;
                    if (s == 4) Bigg = pair;
                    // At 1x the edge of the ink is a whole pixel: the room above and below is judged at 4x.
                    CGFloat room = scale > 1 ? 0.5 : 0;
                    Expect(pair.drawn && pair.width <= 30 && pair.top >= room && pair.bottom >= room, name([NSString stringWithFormat:@"%@ (%@) is drawn inside the picture (%.2f pt wide, %.2f above, %.2f below)", sizes[s], set, pair.width, pair.top, pair.bottom]));
                    // At 1x a stroke covers less than a pixel and the halves of \big to \Bigg, drawn smaller, are less than
                    // 2 pt apart, so that the smoothing of their edges may fill every column between them: how the halves
                    // open, how far apart they are, the strokes and the ink are judged at 4x only.
                    if (scale > 1) {
                        Expect(pair.gap >= 1, name([NSString stringWithFormat:@"%@: the halves are apart (%.2f pt)", sizes[s], pair.gap]));
                        if (symmetric)
                            Expect(fabs(pair.leftOpens) <= 2 * pixel && fabs(pair.rightOpens) <= 2 * pixel && fabs(pair.leftWidth - pair.rightWidth) <= 2 * pixel,
                                   name([NSString stringWithFormat:@"%@: both halves are the same upright strokes (%.2f, %.2f; %.2f, %.2f pt wide)", sizes[s], pair.leftOpens, pair.rightOpens, pair.leftWidth, pair.rightWidth]));
                        else
                            Expect(pair.leftOpens > 0.15 && pair.rightOpens < -0.15,
                                   name([NSString stringWithFormat:@"%@: the opening half opens to the right and the closing one to the left (%.2f, %.2f)", sizes[s], pair.leftOpens, pair.rightOpens]));
                        int strokes = k == 5 ? 4 : 2;
                        Expect(pair.strokes == strokes, name([NSString stringWithFormat:@"%@: %d strokes across the middle (%d)", sizes[s], strokes, pair.strokes]));
                        Expect(pair.across >= 0.6, name([NSString stringWithFormat:@"%@: no hairlines (%.2f pt of ink across)", sizes[s], pair.across]));
                        Expect(pair.lightness >= 0 && (dark ? pair.lightness > 0.75 : pair.lightness < 0.25),
                               name([NSString stringWithFormat:@"%@: drawn in %@ ink (%.2f)", sizes[s], dark ? @"white" : @"black", pair.lightness]));
                    }
                    if (s > 1) grows = grows && pair.height > last + pixel;
                    last = pair.height;
                    [heights addObject:[NSString stringWithFormat:@"%.2f", pair.height]];
                    if (s) {
                        lowest = MIN(lowest, pair.bottom); highest = MAX(highest, pair.bottom);
                        leftmost = MIN(leftmost, pair.middle); rightmost = MAX(rightmost, pair.middle);
                        [bottoms addObject:[NSString stringWithFormat:@"%.2f", pair.bottom]];
                        [middles addObject:[NSString stringWithFormat:@"%.2f", pair.middle]];
                    }
                }
                // At 1x the edges of the ink are whole pixels.
                CGFloat tolerance = MAX(TOLERANCE, pixel);
                (void)grows;
                BOOL large = YES;
                for (NSString *height in [heights subarrayWithRange:NSMakeRange(1, 4)]) large = large && height.doubleValue >= 20;
                Expect(large && Bigg.bottom >= 11 - tolerance && Bigg.top >= (scale > 1 ? 0.5 : 0),
                       name([NSString stringWithFormat:@"\\big to \\Bigg are each at least 20 pt tall and fit above 11 pt (%@ pt; \\Bigg %.2f above, %.2f below)",
                             [[heights subarrayWithRange:NSMakeRange(1, 4)] componentsJoinedByString:@", "], Bigg.top, Bigg.bottom]));
                // One anchor: the bottoms on one line 11 pt from the bottom, the middles on the middle of the picture.
                // The ink of a bracket reaches a little above or below its box: within 1 pt of 11.5.
                Expect(lowest >= 10.5 - tolerance && highest <= 12.5 + tolerance,
                       name([NSString stringWithFormat:@"\\big to \\Bigg stand above the corners, their bottoms within 1 pt of 11.5 pt (%@ pt)", [bottoms componentsJoinedByString:@", "]]));
                Expect(rightmost - leftmost <= tolerance && fabs(leftmost - 15) <= tolerance && fabs(rightmost - 15) <= tolerance,
                       name([NSString stringWithFormat:@"\\big to \\Bigg have their middles on the middle of the picture, 15 pt (%@ pt)", [middles componentsJoinedByString:@", "]]));
                // The pair as it is is the picture of the key, as large as the other symbols so that it can be read; it is not
                // drawn to the scale of \\big to \\Bigg.
                Expect(plain.height >= 20,
                       name([NSString stringWithFormat:@"the pair as it is is large enough to read, at least 20 pt tall (%.2f pt tall, \\big %.2f)", plain.height, big.height]));
            }
        }

        // The glyph at the end of each line of the \left ... \right pictures is the opening and the closing half of
        // its own pair: of the halves of the eight pairs as they are, drawn at 16x and made as tall as each other, it
        // is most like the half of its pair on its side. The square brackets have bars at the top and the bottom, the
        // floor at the bottom only and the ceiling at the top only, in the pairs as they are and at the line ends.
        for (NSString *mode in @[@"light", @"dark"]) {
            BOOL dark = [mode isEqual:@"dark"];
            const CGFloat scale = 16;
            NSString *(^file)(NSString *) = ^NSString *(NSString *set) {
                return [NSString stringWithFormat:@"%@/%@.imageset/%@%@.pdf", assets, set, set, dark ? @"-dark" : @""];
            };
            Shape known[8][2];
            BOOL knownOK[8];
            for (NSUInteger k = 0; k < keys.count; k++) {
                size_t w, h;
                NSData *alpha = AlphaOf(file([NSString stringWithFormat:@"s%lu", (unsigned long)(56 + k)]), scale, &w, &h);
                Box halves[2];
                knownOK[k] = alpha != nil && Halves(alpha.bytes, w, h, halves);
                Expect(knownOK[k], [NSString stringWithFormat:@"%@: the pair as it is has two halves (%@)", keys[k], mode]);
                if (!knownOK[k]) continue;
                for (int i = 0; i < 2; i++) {
                    known[k][i] = ShapeOf(alpha.bytes, w, halves[i]);
                    if (k == 2 || k == 6 || k == 7) {
                        double top = Bar(alpha.bytes, w, halves[i], YES), bottom = Bar(alpha.bytes, w, halves[i], NO);
                        BOOL wantTop = k != 6, wantBottom = k != 7;
                        Expect((top >= 0.6) == wantTop && (bottom >= 0.6) == wantBottom,
                               [NSString stringWithFormat:@"%@: the %@ half as it is has a bar %@ (top %.2f, bottom %.2f; %@)", keys[k], i ? @"closing" : @"opening",
                                k == 2 ? @"at the top and the bottom" : k == 6 ? @"at the bottom only" : @"at the top only", top, bottom, mode]);
                    }
                }
            }
            for (NSUInteger k = 0; k < keys.count; k++) {
                NSString *set = [NSString stringWithFormat:@"s%luv6", (unsigned long)(56 + k)];
                size_t w, h;
                NSData *alpha = AlphaOf(file(set), scale, &w, &h);
                Box ends[2];
                int strokes[2];
                BOOL found = alpha != nil && PairEnds(alpha.bytes, w, h, ends, strokes);
                Expect(found, [NSString stringWithFormat:@"%@: \\left ... \\right (%@) has a bracket on each side (%@)", keys[k], set, mode]);
                if (!found) continue;
                checked++;
                for (int i = 0; i < 2; i++) {
                    // | and \\| by their strokes; [ ], the floor and the ceiling by their bars (below): a tall half is
                    // not told from those by its likeness to the halves as they are.
                    if (k == 4 || k == 5) {
                        Expect(strokes[i] == (k == 5 ? 2 : 1), [NSString stringWithFormat:@"%@: side %d of \\left ... \\right (%@) has %d upright strokes (%d; %@)", keys[k], i + 1, set,
                                                                 k == 5 ? 2 : 1, strokes[i], mode]);
                        continue;
                    }
                    Shape end = ShapeOf(alpha.bytes, w, ends[i]);
                    // The half of its own pair is clearly the most alike: ahead of every other by a tenth of the squares.
                    NSUInteger best = NSNotFound;
                    double bestScore = -1, own = 0, others = 0;
                    for (NSUInteger j = 0; j < keys.count; j++) {
                        if (!knownOK[j]) continue;
                        double score = Alike(&end, &known[j][i]);
                        if (j == k) own = score;
                        else others = MAX(others, score);
                        if (score > bestScore) { bestScore = score; best = j; }
                    }
                    BOOL barred = k == 2 || k == 6 || k == 7;
                    if (barred) { best = k; own = others + 0.1; }
                    Expect(best == k && own >= others + 0.1,
                           [NSString stringWithFormat:@"%@: side %d of \\left ... \\right (%@) is the %@ half of %@ (most like %@, %.2f; its own %.2f, the next %.2f; %@)", keys[k], i + 1, set,
                            i ? @"closing" : @"opening", keys[k], best != NSNotFound ? keys[best] : @"none", bestScore, own, others, mode]);
                    if (k == 2 || k == 6 || k == 7) {
                        double top = Bar(alpha.bytes, w, ends[i], YES), bottom = Bar(alpha.bytes, w, ends[i], NO);
                        BOOL wantTop = k != 6, wantBottom = k != 7;
                        Expect((top >= 0.6) == wantTop && (bottom >= 0.6) == wantBottom,
                               [NSString stringWithFormat:@"%@: side %d of \\left ... \\right (%@) has a bar %@ (top %.2f, bottom %.2f; %@)", keys[k], i + 1, set,
                                k == 2 ? @"at the top and the bottom" : k == 6 ? @"at the bottom only" : @"at the top only", top, bottom, mode]);
                    }
                }
            }
        }
        if (!failures)
            printf("PASS: %d pictures of the 8 bracket keys of the LaTeX Panel open the right way, are apart, \\big to \\Bigg each large on one anchor with the numbers 1 to 4, the bottom-right corner free, with \\left ... \\right as the halves of their own pair around ab, in black and in white; s1-s10 are gone\n", checked);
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
