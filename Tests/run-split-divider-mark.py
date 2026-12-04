#!/usr/bin/env python3
"""
The divider of a split Preview, of a split source and of the single window can be seen on a page
of any color: TSSplitDividerMark lies over the divider with a gray line on each edge and a grip of
the same gray in the middle, on a band of the window's background color; the lines stand out from a
page of that color without being as hard as black (#93). The split views are real NSSplitViews with TSPreviewSplitDivider
in windows that are never ordered on screen; the mark is drawn into a bitmap in light and dark
appearance next to parts of many colors. The mark follows the divider when it moves, when the
split turns side by side, when the window changes its size and when the split view moves to
another view; it hides while a part is hidden and takes no clicks. The single window's hookup is
checked in the sources.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from source_tree import include_args, source_file

MUTATIONS = {
    'no-mark': ('TSPreviewSplitDivider.m', '        _mark = [[TSSplitDividerMark alloc] initWithSplitView:splitView];\n', ''),
    'mark-stays': ('TSPreviewSplitDivider.m', '        [center addObserver:self selector:@selector(partDidChange:) name:NSViewFrameDidChangeNotification object:part];\n', ''),
    'resize-unwatched': ('TSPreviewSplitDivider.m', '        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(partDidChange:)\n                                                   name:NSSplitViewDidResizeSubviewsNotification object:splitView];\n', ''),
    'superview-unwatched': ('TSPreviewSplitDivider.m', '    if (context == TSSplitDividerMarkHiddenContext || context == TSSplitDividerMarkSuperviewContext)\n        [self place];\n', '    if (context == TSSplitDividerMarkSuperviewContext)\n        return;\n    if (context == TSSplitDividerMarkHiddenContext)\n        [self place];\n'),
    'hidden-unwatched': ('TSPreviewSplitDivider.m', '    if (context == TSSplitDividerMarkHiddenContext || context == TSSplitDividerMarkSuperviewContext)\n        [self place];\n', '    if (context == TSSplitDividerMarkHiddenContext)\n        return;\n    if (context == TSSplitDividerMarkSuperviewContext)\n        [self place];\n'),
    'shown-when-folded': ('TSPreviewSplitDivider.m', '        if (part.isHidden || [splitView isSubviewCollapsed:part])\n            show = NO;\n', ''),
    'takes-clicks': ('TSPreviewSplitDivider.m', '- (NSView *)hitTest:(NSPoint)point\n{\n    return nil;\n}\n', ''),
    'black-edge': ('TSPreviewSplitDivider.m', '    NSColor *gray = [NSColor colorWithWhite:dark ? 0.62 : 0.45 alpha:1];\n', '    NSColor *gray = NSColor.blackColor;\n'),
    'faint-edge': ('TSPreviewSplitDivider.m', '    NSColor *gray = [NSColor colorWithWhite:dark ? 0.62 : 0.45 alpha:1];\n', '    NSColor *gray = [NSColor colorWithWhite:dark ? 0.3 : 0.85 alpha:1];\n'),
    'no-edge': ('TSPreviewSplitDivider.m', '        fill(0, gray);\n        fill(length - line, gray);\n', ''),
    'one-edge': ('TSPreviewSplitDivider.m', '        fill(length - line, gray);\n', ''),
    'no-grip': ('TSPreviewSplitDivider.m', '        [[NSBezierPath bezierPathWithRoundedRect:grip xRadius:', '        if (0) [[NSBezierPath bezierPathWithRoundedRect:grip xRadius:'),
    'stays-in-old-view': ('TSPreviewSplitDivider.m', '    if (self.superview != superview)\n        [superview addSubview:self positioned:NSWindowAbove relativeTo:splitView];\n',
                          '    if (self.superview == nil)\n        [superview addSubview:self positioned:NSWindowAbove relativeTo:splitView];\n'),
    'under-the-parts': ('TSPreviewSplitDivider.m', 'positioned:NSWindowAbove relativeTo:splitView];\n    NSRect first', 'positioned:NSWindowBelow relativeTo:splitView];\n    NSRect first'),
    'full-no-mark': ('TSFullSplitDivider.m', '        _mark = [[TSSplitDividerMark alloc] initWithSplitView:splitView];\n', ''),
    'mark-left-behind': ('TSPreviewSplitDivider.m', '    [_mark removeFromSuperview];\n    [_settleTimer invalidate];\n', '    [_settleTimer invalidate];\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ('TSPreviewSplitDivider.m', 'TSFullSplitDivider.m')
original = {name: source_file(root, name).read_text(encoding='latin1') for name in names}
text = dict(original)
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    assert text[name].count(old) == 1, args.mutation
    text[name] = text[name].replace(old, new, 1)

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)
        print('FAIL:', message)

# The single window's divider has the mark too, and takes it away with itself.
full = text['TSFullSplitDivider.m']
check(re.search(r'_lastFold = \[self fold\];\s*_mark = \[\[TSSplitDividerMark alloc\] initWithSplitView:splitView\];', full),
      'the divider of the single window has the mark')
check('    [_mark removeFromSuperview];\n' in full, 'the single window takes its mark away with its divider')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewSplitDivider.h"
static int failures, checks;
static void Check(BOOL ok, NSString *name) { checks++; if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }

@interface Part : NSView
@property (strong) NSColor *color;
@end
@implementation Part
- (void)drawRect:(NSRect)r { [self.color setFill]; NSRectFill(self.bounds); }
@end

static TSSplitDividerMark *MarkOf(NSSplitView *split)
{
    for (NSView *v in split.superview.subviews)
        if ([v isKindOfClass:TSSplitDividerMark.class])
            return (TSSplitDividerMark *)v;
    return nil;
}
// The divider between the two parts, in the coordinates of the split view's superview.
static NSRect Band(NSSplitView *split)
{
    NSRect a = split.subviews[0].frame, b = split.subviews[1].frame, band;
    if (split.isVertical) band = NSMakeRect(NSMaxX(a), 0, NSMinX(b) - NSMaxX(a), NSHeight(split.bounds));
    else band = NSMakeRect(0, NSMaxY(a), NSWidth(split.bounds), NSMinY(b) - NSMaxY(a));
    return [split.superview convertRect:band fromView:split];
}
static BOOL Over(NSSplitView *split)
{
    TSSplitDividerMark *mark = MarkOf(split);
    return mark && !mark.isHidden && NSEqualRects(mark.frame, Band(split));
}
static double Lum(NSColor *c)
{
    c = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    double v[3] = { c.redComponent, c.greenComponent, c.blueComponent }, l[3];
    for (int i = 0; i < 3; i++) l[i] = v[i] <= 0.03928 ? v[i] / 12.92 : pow((v[i] + 0.055) / 1.055, 2.4);
    return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2];
}
static double Contrast(NSColor *a, NSColor *b)
{
    double x = Lum(a), y = Lum(b);
    return (MAX(x, y) + 0.05) / (MIN(x, y) + 0.05);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    for (NSNumber *vertical in @[@NO, @YES]) {
        BOOL v = vertical.boolValue;
        TSSplitDividerMark *leftMark = nil;
        NSWindow *keptWindow = nil;
        @autoreleasepool {
        NSString *kind = v ? @"side by side" : @"top and bottom";
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 600)];
        window.contentView = container;
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:container.bounds];
        split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        split.vertical = v;
        split.dividerStyle = NSSplitViewDividerStyleThick;
        Part *one = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)], *two = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
        [split addSubview:one]; [split addSubview:two];
        [container addSubview:split];
        [split adjustSubviews];
        TSPreviewSplitDivider *divider = [[TSPreviewSplitDivider alloc] initWithSplitView:split];
        [split setPosition:(v ? 320 : 260) ofDividerAtIndex:0];
        Check(Over(split), [kind stringByAppendingString:@": the mark lies over the divider"]);
        Check(MarkOf(split) && [container.subviews indexOfObject:MarkOf(split)] > [container.subviews indexOfObject:split],
              [kind stringByAppendingString:@": the mark is over the parts"]);

        // It follows the divider, the window and the turn of the split.
        [split setPosition:(v ? 200 : 180) ofDividerAtIndex:0];
        Check(Over(split), [kind stringByAppendingString:@": the mark follows the divider"]);
        [window setContentSize:NSMakeSize(800, 650)];
        Check(Over(split), [kind stringByAppendingString:@": the mark follows when the window changes its size"]);
        // The Preview's parts post no frame changes while the window is resized quietly.
        one.postsFrameChangedNotifications = NO; two.postsFrameChangedNotifications = NO;
        [split setPosition:(v ? 260 : 220) ofDividerAtIndex:0];
        [window setContentSize:NSMakeSize(760, 700)];
        Check(Over(split), [kind stringByAppendingString:@": the mark follows while the parts post no frame changes"]);
        one.postsFrameChangedNotifications = YES; two.postsFrameChangedNotifications = YES;
        split.vertical = !v; [split adjustSubviews];
        Check(Over(split), [kind stringByAppendingString:@": the mark follows when the split turns"]);
        split.vertical = v; [split adjustSubviews];

        // It takes no clicks: the split view under it still gets the press on the divider.
        NSRect band = Band(split);
        NSView *hit = [container hitTest:NSMakePoint(NSMidX(band), NSMidY(band))];
        Check(hit == split, [kind stringByAppendingString:@": a press on the divider goes to the split view"]);

        // On a page of any color, the band or the line on each edge stands out from the part: the band
        // from a page far from the window's background color, the line from a page close to it. The
        // line is not as hard as black on a page of the band's color (#93).
        for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            BOOL dark = appearance == NSAppearanceNameDarkAqua;
            window.appearance = [NSAppearance appearanceNamed:appearance];
            NSMutableArray<NSColor *> *colors = [NSMutableArray array];
            for (int g = 0; g <= 255; g += 15)
                [colors addObject:[NSColor colorWithSRGBRed:g / 255.0 green:g / 255.0 blue:g / 255.0 alpha:1]];
            [colors addObject:[NSColor colorWithSRGBRed:40 / 255.0 green:80 / 255.0 blue:160 / 255.0 alpha:1]];
            [colors addObject:[NSColor colorWithSRGBRed:251 / 255.0 green:251 / 255.0 blue:243 / 255.0 alpha:1]];
            [colors addObject:NSColor.windowBackgroundColor];
            double worst = 99, onBand = 99;
            BOOL grip = YES;
            for (NSColor *color in colors) {
                one.color = color; two.color = color;
                [window.contentView layoutSubtreeIfNeeded];
                NSRect bounds = container.bounds;
                NSBitmapImageRep *rep = [container bitmapImageRepForCachingDisplayInRect:bounds];
                [container cacheDisplayInRect:bounds toBitmapImageRep:rep];
                CGFloat sx = rep.pixelsWide / NSWidth(bounds), sy = rep.pixelsHigh / NSHeight(bounds);
                NSRect b = Band(split);
                NSColor *(^at)(CGFloat, CGFloat) = ^NSColor *(CGFloat x, CGFloat y) {
                    return [rep colorAtX:(NSInteger)floor(x * sx) y:(NSInteger)floor((NSHeight(bounds) - y) * sy)];
                };
                NSColor *partColor = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                [NSAppearance setCurrentAppearance:window.effectiveAppearance];
                partColor = [partColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                // Across the divider a fifth of the way along it, away from the grip, one side then the other.
                for (int side = 0; side < 2; side++) {
                    double best = 1;
                    CGFloat across = v ? NSWidth(b) : NSHeight(b);
                    for (CGFloat t = 0.25; t < across / 2; t += 0.5) {
                        CGFloat d = side ? across - t : t;
                        NSColor *c = v ? at(NSMinX(b) + d, NSMinY(b) + NSHeight(b) / 5) : at(NSMinX(b) + NSWidth(b) / 5, NSMinY(b) + d);
                        best = MAX(best, Contrast(c, partColor));
                    }
                    worst = MIN(worst, best);
                    if (color == NSColor.windowBackgroundColor)
                        onBand = MIN(onBand, best);
                }
                NSColor *middle = at(NSMidX(b), NSMidY(b)), *beside = v ? at(NSMidX(b), NSMidY(b) + 40) : at(NSMidX(b) + 40, NSMidY(b));
                if (Contrast(middle, beside) < 1.5)
                    grip = NO;
            }
            NSString *name = [NSString stringWithFormat:@"%@, %@", kind, dark ? @"dark" : @"light"];
            Check(worst >= 2, [NSString stringWithFormat:@"%@: the divider stands out from a part of any color (%.2f)", name, worst]);
            Check(onBand >= 3 && onBand <= 10, [NSString stringWithFormat:@"%@: on a part of the band's color, the lines stand out but are not as hard as black (%.2f)", name, onBand]);
            Check(grip, [name stringByAppendingString:@": the divider has a grip in the middle"]);
        }
        window.appearance = nil;

        // Hidden while a part is hidden, back when it is shown.
        // A part folded away is hidden first, where the divider is still between the two parts.
        two.hidden = YES;
        Check(MarkOf(split).isHidden, [kind stringByAppendingString:@": no mark as soon as a part is hidden"]);
        [split adjustSubviews];
        Check(MarkOf(split).isHidden, [kind stringByAppendingString:@": no mark while a part is hidden"]);
        two.hidden = NO; [split adjustSubviews];
        Check(Over(split), [kind stringByAppendingString:@": the mark is back when the part is shown again"]);

        // Moved to another view at the same size, as the Preview when the sides of the single window are
        // switched: no part changes its frame, and the mark still goes along.
        NSView *same = [[NSView alloc] initWithFrame:container.bounds];
        [container addSubview:same];
        NSRect kept = split.frame;
        [split removeFromSuperview];
        Check(MarkOf(split) == nil || MarkOf(split).isHidden || ![MarkOf(split).superview.subviews containsObject:split],
              [kind stringByAppendingString:@": taken out of its view, the split view leaves no mark behind"]);
        Check([container.subviews indexOfObjectPassingTest:^BOOL(NSView *v, NSUInteger i, BOOL *stop) {
                  return [v isKindOfClass:TSSplitDividerMark.class] && !v.isHidden; }] == NSNotFound,
              [kind stringByAppendingString:@": no mark is left shown where the split view was"]);
        [same addSubview:split];
        split.frame = kept;
        Check(MarkOf(split) != nil && Over(split), [kind stringByAppendingString:@": the mark follows the split view into another view at the same size"]);
        Check(MarkOf(split) && [same.subviews indexOfObject:MarkOf(split)] > [same.subviews indexOfObject:split],
              [kind stringByAppendingString:@": the mark is over the parts in the other view"]);
        // The split view moved to another view takes the mark with it.
        NSView *other = [[NSView alloc] initWithFrame:container.bounds];
        [container addSubview:other];
        [other addSubview:split];
        split.frame = NSInsetRect(other.bounds, 10, 10); [split adjustSubviews];
        Check(MarkOf(split) != nil && Over(split), [kind stringByAppendingString:@": the mark follows the split view into another view"]);

        leftMark = MarkOf(split);
        keptWindow = window;
        divider = nil;
        }
        // Gone with the divider.
        Check(leftMark != nil && leftMark.superview == nil, [(vertical.boolValue ? @"side by side" : @"top and bottom") stringByAppendingString:@": the mark goes away with the divider"]);
        [keptWindow close];
    }
    if (failures) return 1;
    printf("PASS: %d checks\n", checks);
    return 0;
}}
'''

with tempfile.TemporaryDirectory(prefix='texshop-split-divider-mark-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='latin1')
    (tmp / 'TSPreviewSplitDivider.m').write_text(text['TSPreviewSplitDivider.m'], encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', *include_args(root),
                    '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSPreviewSplitDivider.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root / 'Sources/Windows/TSDocumentWindowGlass.m'),
                    '-o', str(tmp / 'probe')], check=True)
    home = tmp / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=300,
                            env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'})
    print(result.stdout, end='')
    if result.returncode:
        print(result.stderr[-2000:], end='')
        failures.append('probe')

if args.mutation:
    if not failures:
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif failures:
    sys.exit('FAIL')
