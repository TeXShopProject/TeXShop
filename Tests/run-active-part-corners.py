#!/usr/bin/env python3
"""The line along the part in use follows the rounded corners of the part (#93).

The mark of a divider rounds off the corners of the parts at both ends of the divider, and on macOS 26
and later the window cuts its own corners off along continuous curves. The line along the part in use
lies along the inside of what can be seen of the part, 2 points wide, around those corners too, so
that it is not cut off there.

Compiles the production TSActivePartLine class with the production TSSplitDividerMark
(TSPreviewSplitDivider.m) and TSDocumentWindowGlass.m, in titled windows whose content runs under the
title bar, which are never ordered on screen. For parts one above the other and side by side, a part
at the bottom of the window, above a bar like the status bar of the source, and parts that reach 2
points below the window as those of the Preview do, the line, the mark and the window's rounded shape
(a layer with continuous corners of the window's radius) are drawn at twice the size and read back:
every pixel that can be seen and lies within 1.5 points of the edge of what can be seen is the accent
color, and every pixel farther than 2.5 points from it is not. The line is drawn again when it moves in
its window without changing its size. TSDocumentWindowCornerRadius tells the radius the window has on
macOS 27, 16 points on macOS 26, and 0 on earlier systems and for no window. Nothing is shown on screen
and no user settings are read.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import verify_embedded
from source_tree import include_args
from mutation_outcome import broken, replace_counted, require_failed_check

MUTATIONS = ['square-line', 'no-window-corners', 'no-mark-corners',
             'window-radius-10', 'not-redrawn-when-moved', 'thick-line', 'no-full-screen-guard', 'only-inner-mark']
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=MUTATIONS)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
preview_source = (root/'Sources/Windows/TSPreviewWindow.m').read_text()
glass_source = (root/'Sources/Windows/TSDocumentWindowGlass.m').read_text()
divider_source = (root/'Sources/Preview/TSPreviewSplitDivider.m').read_text(encoding='latin1')

fragments = []
def span(source, first, last):
    start = source.index(first); end = source.index(last, start) + len(last)
    fragment = source[start:end]
    fragments.append(('statements:' + first, source, fragment))
    return fragment

line_class = span(preview_source, '@interface TSActivePartLine : NSView', '''    [self stopWatchingWindow];
}

@end''')

def mutate(text, old, new):
    return replace_counted(text, old, new, args.mutation)
if args.mutation == 'square-line':
    line_class = mutate(line_class, '''    NSBezierPath *window = [self windowShape];
    NSArray<NSBezierPath *> *pieces = [self roundedOffCorners];''', '''    NSBezierPath *window = nil;
    NSArray<NSBezierPath *> *pieces = @[];''')
elif args.mutation == 'no-window-corners':
    line_class = mutate(line_class, '    NSBezierPath *window = [self windowShape];', '    NSBezierPath *window = nil;')
elif args.mutation == 'no-mark-corners':
    line_class = mutate(line_class, '    NSArray<NSBezierPath *> *pieces = [self roundedOffCorners];', '    NSArray<NSBezierPath *> *pieces = @[];')
elif args.mutation == 'window-radius-10':
    glass_source = mutate(glass_source, '        return radii ? MAX(radii.bottomLeft, radii.bottomRight) : 0;', '        return radii ? 10 : 0;')
elif args.mutation == 'not-redrawn-when-moved':
    line_class = mutate(line_class, '''        self.originInWindow = origin;
        self.needsDisplay = YES;''', '''        self.originInWindow = origin;''')
elif args.mutation == 'no-full-screen-guard':
    glass_source = mutate(glass_source, '    if (window == nil || (window.styleMask & NSWindowStyleMaskFullScreen))\n        return 0;\n    if (@available(macOS 27.0, *))',
                          '    if (window == nil)\n        return 0;\n    if (@available(macOS 27.0, *))')
elif args.mutation == 'only-inner-mark':
    line_class = mutate(line_class, '    for (NSView *view = self.superview; view.superview != nil; view = view.superview)',
                        '    for (NSView *view = self.superview; view.superview != nil && ![view isKindOfClass: [NSSplitView class]]; view = view.superview)')
elif args.mutation == 'thick-line':
    line_class = mutate(line_class, '        edge.lineWidth = 4;', '        edge.lineWidth = 6;')

program = r'''
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "TestAppKitIsolation.h"
#import "TSDocumentWindowGlass.h"
#import "TSPreviewSplitDivider.h"

@protocol TSActivePartLineOwner <NSObject>
- (void)showActivePart;
@end

LINECLASS

static int checks, failures;
static void Check(BOOL ok, NSString *what) {
    checks++;
    if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); }
}

// A view drawn at twice its size into a bitmap of its own.
static NSBitmapImageRep *Drawn(NSView *view) {
    NSRect bounds = view.bounds;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(NSWidth(bounds) * 2) pixelsHigh:(NSInteger)(NSHeight(bounds) * 2)
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = bounds.size;
    [view cacheDisplayInRect:bounds toBitmapImageRep:rep];
    return rep;
}
// The pixel of a view's bitmap at a point of the view.
static void Pixel(NSBitmapImageRep *rep, NSView *view, NSPoint p, NSUInteger px[4]) {
    NSInteger x = (NSInteger)floor(p.x * 2), y = view.isFlipped ? (NSInteger)floor(p.y * 2) : (NSInteger)floor((NSHeight(view.bounds) - p.y) * 2);
    px[0] = px[1] = px[2] = px[3] = 0;
    if (x < 0 || y < 0 || x >= rep.pixelsWide || y >= rep.pixelsHigh) return;
    [rep getPixel:px atX:x y:y];
}

// The window's shape: a layer with continuous corners of the window's radius, at twice the size.
static NSBitmapImageRep *WindowShape(NSWindow *window, CGFloat radius) {
    NSSize size = window.frame.size;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(size.width * 2) pixelsHigh:(NSInteger)(size.height * 2)
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    CGContextScaleCTM(context.CGContext, 2, 2);
    CALayer *layer = [CALayer layer];
    layer.frame = CGRectMake(0, 0, size.width, size.height);
    layer.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
    layer.cornerRadius = radius;
    layer.cornerCurve = kCACornerCurveContinuous;
    [layer renderInContext:context.CGContext];
    [context flushGraphics];
    return rep;
}

static BOOL IsAccent(NSUInteger px[4]) {
    NSColor *accent = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
    if (px[3] < 128) return NO;
    double r = px[0] / 255.0, g = px[1] / 255.0, b = px[2] / 255.0, a = px[3] / 255.0;
    // Unpremultiplied.
    r /= a; g /= a; b /= a;
    return fabs(r - accent.redComponent) < 0.12 && fabs(g - accent.greenComponent) < 0.12 && fabs(b - accent.blueComponent) < 0.12;
}

// Checks the line of `part` against what can be seen of it: inside the line's frame, inside the window's
// rounded shape, and not painted over by the mark.
static void CheckLine(NSString *name, NSView *part, NSArray<NSView *> *marks, CGFloat windowRadius) {
    TSActivePartLine *line = nil;
    for (NSView *subview in part.subviews) if ([subview isKindOfClass:TSActivePartLine.class]) line = (TSActivePartLine *)subview;
    [line placeInPart];
    NSWindow *window = part.window;
    NSBitmapImageRep *drawn = Drawn(line), *shape = windowRadius > 0 ? WindowShape(window, windowRadius) : nil;
    NSMutableArray<NSBitmapImageRep *> *marksDrawn = [NSMutableArray array];
    for (NSView *mark in marks) [marksDrawn addObject:Drawn(mark)];
    NSInteger W = drawn.pixelsWide, H = drawn.pixelsHigh;
    // Whether each pixel of the line's frame can be seen.
    BOOL *seen = calloc(W * H, sizeof(BOOL));
    for (NSInteger y = 0; y < H; y++)
        for (NSInteger x = 0; x < W; x++) {
            NSPoint p = NSMakePoint((x + 0.5) / 2, NSHeight(line.bounds) - (y + 0.5) / 2);
            BOOL painted = NO;
            for (NSUInteger m = 0; m < marks.count; m++) {
                NSUInteger px[4];
                Pixel(marksDrawn[m], marks[m], [line convertPoint:p toView:marks[m]], px);
                if (px[3] > 127) painted = YES;
            }
            BOOL inside = YES;
            if (shape) {
                NSPoint w = [line convertPoint:p toView:nil];
                NSInteger sx = (NSInteger)floor(w.x * 2), sy = (NSInteger)floor((NSHeight(window.frame) - w.y) * 2);
                NSUInteger s[4] = {0, 0, 0, 0};
                if (sx >= 0 && sy >= 0 && sx < shape.pixelsWide && sy < shape.pixelsHigh) [shape getPixel:s atX:sx y:sy];
                inside = s[3] > 127;
            }
            seen[y * W + x] = inside && !painted;
        }
    // The distance of each pixel that can be seen from the nearest one that cannot (outside the frame
    // counts as not seen), in points, up to 4.
    int good = 0, missing = 0, extra = 0, roundedSeen = 0;
    NSMutableArray *examples = [NSMutableArray array];
    for (NSInteger y = 0; y < H; y++)
        for (NSInteger x = 0; x < W; x++) {
            if (!seen[y * W + x]) continue;
            double nearest = 99;
            for (NSInteger dy = -8; dy <= 8; dy++)
                for (NSInteger dx = -8; dx <= 8; dx++) {
                    NSInteger qx = x + dx, qy = y + dy;
                    BOOL other = qx < 0 || qy < 0 || qx >= W || qy >= H || !seen[qy * W + qx];
                    if (other) nearest = MIN(nearest, hypot(dx, dy) / 2);
                }
            if (nearest > 4) continue;
            // Pixels near the corners that the window or the mark cut off.
            BOOL nearEdgeOfFrame = x < 6 || y < 6 || x >= W - 6 || y >= H - 6;
            if (!nearEdgeOfFrame) roundedSeen++;
            NSUInteger px[4];
            [drawn getPixel:px atX:x y:y];
            BOOL accent = IsAccent(px);
            if (nearest >= 0.7 && nearest <= 1.5) {
                if (accent) good++; else { missing++; if (examples.count < 3) [examples addObject:[NSString stringWithFormat:@"missing at %.1f,%.1f (%.1f from the edge)", x / 2.0, (H - y) / 2.0, nearest]]; }
            } else if (nearest >= 2.6 && accent) {
                extra++; if (examples.count < 3) [examples addObject:[NSString stringWithFormat:@"too far in at %.1f,%.1f (%.1f from the edge)", x / 2.0, (H - y) / 2.0, nearest]];
            }
        }
    free(seen);
    Check(good > 0 && missing == 0, [NSString stringWithFormat:@"%@: the line lies along every edge of what can be seen (%d pixels, %d missing) %@", name, good, missing, [examples componentsJoinedByString:@"; "]]);
    Check(extra == 0, [NSString stringWithFormat:@"%@: the line is 2 points wide (%d pixels farther in) %@", name, extra, [examples componentsJoinedByString:@"; "]]);
}

// How often a line is asked to be drawn again.
static int redisplays;
static void CountRedisplays(void) {
    IMP original = [NSView instanceMethodForSelector:@selector(setNeedsDisplay:)];
    class_addMethod(TSActivePartLine.class, @selector(setNeedsDisplay:), imp_implementationWithBlock(^(NSView *view, BOOL flag) {
        if (flag) redisplays++;
        ((void (*)(id, SEL, BOOL))original)(view, @selector(setNeedsDisplay:), flag);
    }), "v@:c");
}

// A window that says it is in full screen, without going there, once it is made: AppKit makes the frame
// of a window in full screen without rounded corners.
@interface FullScreenWindow : NSWindow
@property BOOL saysFullScreen;
@end
@implementation FullScreenWindow
- (NSWindowStyleMask)styleMask { return super.styleMask | (self.saysFullScreen ? NSWindowStyleMaskFullScreen : 0); }
@end

@interface PlainView : NSView
@property (strong) NSColor *color;
@end
@implementation PlainView
- (void)drawRect:(NSRect)r { [self.color setFill]; NSRectFill(r); }
@end

// A window like a document window, its content under the title bar, with a split view of two parts,
// placed at `splitFrame` in the content view, and the mark of its divider; the line along part `which`.
static NSWindow *MakeWindow(BOOL vertical, NSRect splitFrame, NSUInteger which, NSSplitView **outSplit, TSSplitDividerMark **outMark) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 500)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = window.contentView;
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:splitFrame];
    split.vertical = vertical;
    split.dividerStyle = NSSplitViewDividerStyleThick;
    for (int i = 0; i < 2; i++) {
        PlainView *part = [[PlainView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        part.color = NSColor.whiteColor;
        [split addSubview:part];
    }
    [content addSubview:split];
    [split adjustSubviews];
    TSSplitDividerMark *mark = [[TSSplitDividerMark alloc] initWithSplitView:split];
    [mark place];
    TSActivePartLine *line = [[TSActivePartLine alloc] initWithFrame:NSZeroRect];
    line.autoresizingMask = NSViewNotSizable;
    [split.subviews[which] addSubview:line positioned:NSWindowAbove relativeTo:nil];
    line.shown = YES;
    [content layoutSubtreeIfNeeded];
    [line placeInPart];
    *outSplit = split; *outMark = mark;
    return window;
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    CountRedisplays();
    NSInteger major = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;

    // The radius of the window's corners.
    {
        Check(TSDocumentWindowCornerRadius(nil) == 0, @"no window has no rounded corners");
        FullScreenWindow *full = [[FullScreenWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 500)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
        full.releasedWhenClosed = NO;
        Check(TSDocumentWindowCornerRadius(full) > 0 || major < 26, @"the same window out of full screen has rounded corners");
        full.saysFullScreen = YES;
        Check(TSDocumentWindowCornerRadius(full) == 0, @"a window in full screen has no rounded corners");
        [full close];
        NSSplitView *split; TSSplitDividerMark *mark;
        NSWindow *window = MakeWindow(NO, NSMakeRect(0, 0, 600, 500), 0, &split, &mark);
        CGFloat radius = TSDocumentWindowCornerRadius(window);
        if (major >= 27) {
            NSViewCornerRadii *radii = window.contentView.superview.effectiveCornerRadii;
            Check(radii != nil && radius == MAX(radii.bottomLeft, radii.bottomRight) && radius > 0,
                  [NSString stringWithFormat:@"on macOS 27 the window tells its radius (%g)", radius]);
        } else if (major == 26)
            Check(radius == 16, [NSString stringWithFormat:@"on macOS 26 the radius is 16 points (%g)", radius]);
        else
            Check(radius == 0, [NSString stringWithFormat:@"before macOS 26 the line leaves the window's corners as they are (%g)", radius]);
        [window close];
    }

    struct { const char *name; BOOL vertical; NSRect split; NSUInteger which; } cases[] = {
        // Parts one above the other: the lower one at the window's bottom corners and the divider's ends.
        {"lower part", NO, NSMakeRect(0, 0, 600, 500), 1},
        // The upper part: its top below the title bar, its bottom corners at the divider's ends.
        {"upper part", NO, NSMakeRect(0, 0, 600, 500), 0},
        // Side by side.
        {"left part", YES, NSMakeRect(0, 0, 600, 500), 0},
        {"right part", YES, NSMakeRect(0, 0, 600, 500), 1},
        // Above a bar at the bottom, as the source above its status bar: no corner of the window.
        {"lower part above a bar", NO, NSMakeRect(0, 24, 600, 476), 1},
        {"left part above a bar", YES, NSMakeRect(0, 24, 600, 476), 0},
        // Parts that reach 2 points below the window, as those of the Preview: the corners of the mark
        // at the bottom end of the divider lie below the window.
        {"left part below the window", YES, NSMakeRect(0, -2, 600, 502), 0},
        {"right part below the window", YES, NSMakeRect(0, -2, 600, 502), 1},
        {"lower part below the window", NO, NSMakeRect(0, -2, 600, 502), 1},
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        NSSplitView *split; TSSplitDividerMark *mark;
        NSWindow *window = MakeWindow(cases[i].vertical, cases[i].split, cases[i].which, &split, &mark);
        [split setPosition:(cases[i].vertical ? 300 : 250) ofDividerAtIndex:0];
        [mark place];
        CheckLine(@(cases[i].name), split.subviews[cases[i].which], @[mark], TSDocumentWindowCornerRadius(window));
        // The mark rounds off the corners at the divider's ends: the line goes around them.
        __block int corners = 0;
        [mark enumerateRoundedCornersInWindow:^(NSPoint corner, NSPoint center) { corners++; }];
        Check(corners == 4, [NSString stringWithFormat:@"%s: the mark tells the four corners it rounds off (%d)", cases[i].name, corners]);
        [window close];
    }

    // Splits inside a split, as in the single window: the source or the Preview split inside one side.
    // The mark of the outer divider rounds off the corners of the inner parts beside it.
    for (int side = 0; side < 2; side++)
        for (int inner = 0; inner < 2; inner++)
            for (NSUInteger which = 0; which < 2; which++) {
                NSSplitView *outer; TSSplitDividerMark *outerMark;
                NSWindow *window = MakeWindow(YES, NSMakeRect(0, 0, 600, 500), 0, &outer, &outerMark);
                [outer.subviews[0].subviews.lastObject removeFromSuperview];
                NSView *holder = outer.subviews[side];
                NSSplitView *split = [[NSSplitView alloc] initWithFrame:holder.bounds];
                split.vertical = inner == 1;
                split.dividerStyle = NSSplitViewDividerStyleThick;
                split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
                for (int i = 0; i < 2; i++) {
                    PlainView *part = [[PlainView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
                    part.color = NSColor.whiteColor;
                    [split addSubview:part];
                }
                [holder addSubview:split];
                [split adjustSubviews];
                TSSplitDividerMark *mark = [[TSSplitDividerMark alloc] initWithSplitView:split];
                [outer setPosition:300 ofDividerAtIndex:0];
                [split setPosition:(inner ? 150 : 250) ofDividerAtIndex:0];
                [outerMark place];
                [mark place];
                TSActivePartLine *line = [[TSActivePartLine alloc] initWithFrame:NSZeroRect];
                line.autoresizingMask = NSViewNotSizable;
                [split.subviews[which] addSubview:line positioned:NSWindowAbove relativeTo:nil];
                line.shown = YES;
                NSString *name = [NSString stringWithFormat:@"%@ side, parts %@, %@ part", side ? @"right" : @"left", inner ? @"side by side" : @"one above the other", which ? @"second" : @"first"];
                CheckLine(name, split.subviews[which], @[mark, outerMark], TSDocumentWindowCornerRadius(window));
                [window close];
            }

    // In dark windows too.
    {
        NSSplitView *split; TSSplitDividerMark *mark;
        NSWindow *window = MakeWindow(NO, NSMakeRect(0, 0, 600, 500), 1, &split, &mark);
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        for (NSView *part in split.subviews) ((PlainView *)part).color = [NSColor colorWithWhite:0.15 alpha:1];
        [split setPosition:250 ofDividerAtIndex:0];
        [mark place];
        [window.contentView.superview.effectiveAppearance performAsCurrentDrawingAppearance:^{
            CheckLine(@"lower part, dark", split.subviews[1], @[mark], TSDocumentWindowCornerRadius(window));
        }];
        [window close];
    }

    // A hidden mark rounds nothing off, and the line keeps square corners there.
    {
        NSSplitView *split; TSSplitDividerMark *mark;
        NSWindow *window = MakeWindow(NO, NSMakeRect(0, 24, 600, 476), 1, &split, &mark);
        [split setPosition:250 ofDividerAtIndex:0];
        mark.hidden = YES;
        __block int corners = 0;
        [mark enumerateRoundedCornersInWindow:^(NSPoint corner, NSPoint center) { corners++; }];
        Check(corners == 0, @"a hidden mark tells no corners");
        NSView *part = split.subviews[1];
        TSActivePartLine *line = part.subviews.lastObject;
        NSBitmapImageRep *drawn = Drawn(line);
        NSUInteger px[4];
        Pixel(drawn, line, NSMakePoint(0.5, NSHeight(line.bounds) - 0.5), px);
        Check(IsAccent(px), @"beside a hidden mark the line keeps a square corner");
        [window close];
    }

    // The line is drawn again when it moves in its window without changing its size: the corners of
    // the window and of the dividers are where it lies in the window.
    {
        NSSplitView *split; TSSplitDividerMark *mark;
        NSWindow *window = MakeWindow(NO, NSMakeRect(0, 24, 600, 476), 1, &split, &mark);
        TSActivePartLine *line = split.subviews[1].subviews.lastObject;
        [line placeInPart];
        redisplays = 0;
        [line placeInPart];
        Check(redisplays == 0, @"the line is not drawn again while it stays where it is");
        NSRect before = line.frame;
        // The split view tells the line that it moved, and the line places itself again.
        redisplays = 0;
        [split setFrameOrigin:NSMakePoint(0, 0)];
        [line placeInPart];
        Check(NSEqualRects(line.frame, before) && redisplays > 0, @"the line is drawn again when it moves in its window");
        [window close];
    }

    // A rectangle with continuous corners is the shape of a layer with continuous corners.
    {
        NSRect rect = NSMakeRect(0, 0, 120, 90);
        NSBitmapImageRep *path = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:480 pixelsHigh:360 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        path.size = rect.size;
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:path];
        [NSColor.blackColor setFill];
        [[TSActivePartLine continuousRoundedRect:rect radius:16] fill];
        [NSGraphicsContext restoreGraphicsState];
        NSBitmapImageRep *layer = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:480 pixelsHigh:360 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:layer];
        CGContextScaleCTM(context.CGContext, 4, 4);
        CALayer *shape = [CALayer layer];
        shape.frame = rect; shape.backgroundColor = CGColorGetConstantColor(kCGColorBlack); shape.cornerRadius = 16; shape.cornerCurve = kCACornerCurveContinuous;
        [shape renderInContext:context.CGContext];
        [context flushGraphics];
        int differ = 0;
        for (NSInteger y = 0; y < 360; y++)
            for (NSInteger x = 0; x < 480; x++) {
                NSUInteger a[4], b[4];
                [path getPixel:a atX:x y:y]; [layer getPixel:b atX:x y:y];
                if (labs((long)a[3] - (long)b[3]) > 100) differ++;
            }
        Check(differ == 0, [NSString stringWithFormat:@"the continuous corners follow those of a layer (%d pixels differ at 4x)", differ]);
    }

    if (failures) { printf("FAIL: %d of %d checks\n", failures, checks); return 1; }
    printf("PASS: %d checks\n", checks);
    return 0;
}}
'''
assert program.count('LINECLASS') == 1
program = program.replace('LINECLASS', line_class)
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='texshop-active-part-corners-') as temp:
    temp = Path(temp)
    (temp/'test.m').write_text(program)
    (temp/'TSDocumentWindowGlass.m').write_text(glass_source)
    (temp/'TSPreviewSplitDivider.m').write_text(divider_source, encoding='latin1')
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wno-objc-property-no-attribute', '-Wno-deprecated-declarations',
                            '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', '-I', str(root/'Tests'), *include_args(root),
                            str(temp/'test.m'), str(temp/'TSDocumentWindowGlass.m'), str(temp/'TSPreviewSplitDivider.m'),
                            str(root/'Sources/Preview/TSPreviewScrollerKeeper.m'), '-o', str(temp/'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = temp/'home'; (home/'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(temp/'test')], capture_output=True, text=True, timeout=600,
                            env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(temp) + '/'})
    output = (result.stdout + result.stderr).strip()
    print(output)
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line for line in output.splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first.strip()}')
    else:
        sys.exit(result.returncode)
