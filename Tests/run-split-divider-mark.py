#!/usr/bin/env python3
"""
The divider of a split Preview, of a split source and of the single window can be seen as on iPadOS
and macOS (#93): TSSplitDividerMark lies over the divider with a band of a gray set apart from every
color the parts tell (the background of the source, the paper and the backdrop of the Preview), darker
than all of them where it can be, the corners of the parts rounded off at its ends, and a grip in the
middle. The band is chosen for every gray and pair of grays, and drawn into an sRGB bitmap next to
parts of many colors, read back as raw pixels. It is drawn again when a source or a Preview says
its colors changed. The split views are real NSSplitViews with TSPreviewSplitDivider in windows that
are never ordered on screen. The mark follows the divider when it moves, when the split turns side by
side, when the window changes its size and when the split view moves to another view; it hides while
a part is hidden and takes no clicks. In a window whose content runs under the toolbar, the divider
of parts side by side starts below the toolbar, so that none of it shows through the title bar. Every divider in a window is of one gray (#114): the band of a split inside a
split, as the source's in the single window, is set apart from the colors of every part of the outer split,
and from its own parts again once the other side is folded away. The single window's hookup, and where the source and the
Preview tell their colors, are checked in the sources.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from source_tree import include_args, source_file

MUTATIONS = {
    'no-mark': ('TSPreviewSplitDivider.m', '        _mark = [[TSSplitDividerMark alloc] initWithSplitView:splitView];\n', ''),
    'mark-stays': ('TSPreviewSplitDivider.m', '        [center addObserver:self selector:@selector(partDidChange:) name:NSViewFrameDidChangeNotification object:part];\n', ''),
    'resize-unwatched': ('TSPreviewSplitDivider.m', '        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(partDidChange:)\n                                                   name:NSSplitViewDidResizeSubviewsNotification object:splitView];\n', ''),
    'superview-unwatched': ('TSPreviewSplitDivider.m', '    if (context == TSSplitDividerMarkHiddenContext || context == TSSplitDividerMarkSuperviewContext || context == TSSplitDividerMarkLayoutContext)\n        [self place];\n', '    if (context == TSSplitDividerMarkSuperviewContext)\n        return;\n    if (context == TSSplitDividerMarkHiddenContext || context == TSSplitDividerMarkLayoutContext)\n        [self place];\n'),
    'hidden-unwatched': ('TSPreviewSplitDivider.m', '    if (context == TSSplitDividerMarkHiddenContext || context == TSSplitDividerMarkSuperviewContext || context == TSSplitDividerMarkLayoutContext)\n        [self place];\n', '    if (context == TSSplitDividerMarkHiddenContext)\n        return;\n    if (context == TSSplitDividerMarkSuperviewContext || context == TSSplitDividerMarkLayoutContext)\n        [self place];\n'),
    'shown-when-folded': ('TSPreviewSplitDivider.m', '        if (part.isHidden || [splitView isSubviewCollapsed:part])\n            show = NO;\n', ''),
    'takes-clicks': ('TSPreviewSplitDivider.m', '- (NSView *)hitTest:(NSPoint)point\n{\n    return nil;\n}\n', ''),
    'window-band': ('TSPreviewSplitDivider.m', '    NSColor *bandColor = [TSSplitDividerMark bandColorBesideColors:colors inAppearance:self.effectiveAppearance];\n', '    NSColor *bandColor = NSColor.windowBackgroundColor;\n'),
    'light-strip-in-dark': ('TSPreviewSplitDivider.m', '    NSColor *bandColor = [TSSplitDividerMark bandColorBesideColors:colors inAppearance:self.effectiveAppearance];\n', '    NSColor *bandColor = [TSSplitDividerMark bandColorBesideColors:colors];\n'),
    'window-color-beside-dark': ('TSPreviewSplitDivider.m', '        if (TSLuminance(color) + 0.05 < farEnough)\n            return band;\n', '        if (NO)\n            return band;\n'),
    'first-light-is-enough': ('TSPreviewSplitDivider.m', '        if (TSLuminance(color) + 0.05 < farEnough)\n            return band;\n', '        return TSLuminance(color) + 0.05 < farEnough ? band : window;\n'),
    'lighter-first': ('TSPreviewSplitDivider.m', '    if (low / t >= 0.05)\n        return TSGrayOfLuminance(low / t - 0.05);\n', ''),
    'no-between': ('TSPreviewSplitDivider.m', '    if (darkest / 0.05 >= MAX(lightest, sqrt(best)))\n', '    if (darkest / 0.05 >= MAX(lightest, 0))\n'),
    'band-too-dark': ('TSPreviewSplitDivider.m', 'static const double TSSplitBandContrast = 1.5;', 'static const double TSSplitBandContrast = 3;'),
    'first-color-only': ('TSPreviewSplitDivider.m', '        for (NSColor *color in TSPartColors(part)) {\n', '        for (NSColor *color in [TSPartColors(part) subarrayWithRange:NSMakeRange(0, MIN(1, TSPartColors(part).count))]) {\n'),
    'own-parts-only': ('TSPreviewSplitDivider.m', '    for (NSView *part in TSBandPartsOfSplitView(splitView))\n', '    for (NSView *part in splitView.subviews)\n'),
    'outermost-split-missed': ('TSPreviewSplitDivider.m', '            outer = (NSSplitView *)view; // Swift: view as? NSSplitView\n', '            break;\n'),
    'fold-unposted': ('TSFullSplitDivider.m', '    [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:self.splitView];\n', ''),
    'no-text-view': ('TSPreviewSplitDivider.m', '                return @[textView.backgroundColor];\n', '                return @[];\n'),
    'dark-grip-on-dark-band': ('TSPreviewSplitDivider.m', 'l * TSSplitGripContrast <= 1.05 ? l * TSSplitGripContrast - 0.05 : l / TSSplitGripContrast - 0.05', 'l / TSSplitGripContrast >= 0.05 ? l / TSSplitGripContrast - 0.05 : MIN(1.05, l * TSSplitGripContrast) - 0.05'),
    'faint-grip': ('TSPreviewSplitDivider.m', 'static const double TSSplitGripContrast = 3;', 'static const double TSSplitGripContrast = 1.3;'),
    'small-grip': ('TSPreviewSplitDivider.m', 'static const CGFloat TSSplitDividerMarkGripLength = 44;', 'static const CGFloat TSSplitDividerMarkGripLength = 30;'),
    'no-corners': ('TSPreviewSplitDivider.m', '        [path fill];\n', ''),
    'colors-unheard': ('TSPreviewSplitDivider.m', '        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(colorsDidChange:)\n                                                   name:TSSplitDividerColorsDidChangeNotification object:nil];\n', ''),
    'paper-unposted': ('MyPDFKitView.m', '    TSRedrawPreviewPages(self);\n    [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:self];\n', '    TSRedrawPreviewPages(self);\n'),
    'theme-unposted': ('TSDocument-Color.m', '    [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:self];\n', ''),
    'no-backdrop': ('MyPDFKitView.m', '        if (backdrop)\n            [colors addObject:inverted ? TSPreviewInvertedColor(backdrop) : backdrop];\n', ''),
    'dark-paper-as-is': ('MyPDFKitView.m', '        [colors addObject:inverted ? TSPreviewInvertedColor(NSColor.whiteColor) : shown];\n', '        [colors addObject:shown];\n'),
    'flash-followed': ('TSTextView.m', '    NSColor *color = self.document.sourceThemeBackgroundColor ?: self.backgroundColor;\n', '    NSColor *color = self.backgroundColor;\n'),
    'gutter-in-window-look': ('MyPDFKitView.m', '    NSAppearance *gutter = TSPreviewGutterIsAqua(self, inverted)\n', '    NSAppearance *gutter = NO\n'),
    'inversion-identity': ('TSPreviewAppearance.h', 'static inline NSColor *TSPreviewInvertedColor(NSColor *color) {\n', 'static inline NSColor *TSPreviewInvertedColor(NSColor *color) {\n    return color;\n'),
    'fullscreen-gutter-light': ('TSPreviewAppearance.h', '    return invert || !TSPreviewFullScreenChromeIsDark(view);\n', '    return YES;\n'),
    'corners-overflow': ('TSPreviewSplitDivider.m', '    NSRectClip([self convertRect:self.splitView.bounds fromView:self.splitView]);\n', ''),
    'no-grip': ('TSPreviewSplitDivider.m', '        [[NSBezierPath bezierPathWithRoundedRect:grip xRadius:', '        if (0) [[NSBezierPath bezierPathWithRoundedRect:grip xRadius:'),
    'stays-in-old-view': ('TSPreviewSplitDivider.m', '    if (self.superview != superview)\n        [superview addSubview:self positioned:NSWindowAbove relativeTo:splitView];\n',
                          '    if (self.superview == nil)\n        [superview addSubview:self positioned:NSWindowAbove relativeTo:splitView];\n'),
    'under-the-parts': ('TSPreviewSplitDivider.m', 'positioned:NSWindowAbove relativeTo:splitView];\n    NSRect first', 'positioned:NSWindowBelow relativeTo:splitView];\n    NSRect first'),
    'full-no-mark': ('TSFullSplitDivider.m', '        _mark = [[TSSplitDividerMark alloc] initWithSplitView:splitView];\n', ''),
    'under-the-toolbar': ('TSPreviewSplitDivider.m', '        top = MIN(MAX(0, splitView.safeAreaInsets.top), NSHeight(band));\n', ''),
    'placed-too-early': ('TSPreviewSplitDivider.m', '        [self performSelector:@selector(placeAfterWindowLayout) withObject:nil afterDelay:0 inModes:@[NSRunLoopCommonModes]];\n', ''),
    'put-back': ('TSPreviewSplitDivider.m', '    if (self.superview == nil)\n        return;\n    [self.window layoutIfNeeded];\n', '    [self.window layoutIfNeeded];\n'),
    'toolbar-unwatched': ('TSPreviewSplitDivider.m', '        [window addObserver:self forKeyPath:@"contentLayoutRect" options:0 context:TSSplitDividerMarkLayoutContext];\n        self.watchesWindow = YES;\n', ''),
    'mark-left-behind': ('TSPreviewSplitDivider.m', '        [mark takeAway];\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ('TSPreviewSplitDivider.m', 'TSFullSplitDivider.m', 'MyPDFKitView.m', 'TSDocument-Color.m', 'TSTextView.m', 'TSPreviewAppearance.h')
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
# A side folded away or back changes the colors beside the source's divider: the marks are told (#114).
check(re.search(r'self\.lastFold = fold;\s*(?://[^\n]*\n\s*)*\[NSNotificationCenter\.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:self\.splitView\];', full),
      'the single window says when a side folds away or back')
check(re.search(r'_lastFold = \[self fold\];\s*_mark = \[\[TSSplitDividerMark alloc\] initWithSplitView:splitView\];', full),
      'the divider of the single window has the mark')
check('    TSSplitDividerMark *mark = _mark;\n' in full and '        [mark takeAway];\n' in full,
      'the single window takes its mark away with its divider')

# The Preview tells its paper and its backdrop, through the luminosity filter when its pages are shown dark,
# and says when its paper changes; the source tells the background of its theme, not a flash of the
# background, and says when the theme changes.
pdf = text['MyPDFKitView.m']
method = re.search(r'- \(NSArray<NSColor \*> \*\)splitDividerBackgroundColors\n\{(.*?)\n\}', pdf, re.S)
check(re.search(r'@interface MyPDFKitView \(\) <[^>]*TSSplitDividerColors', pdf), 'the Preview tells the divider its colors')
check(method and 'TSPreviewShouldInvert' in method.group(1) and 'inverted ? TSPreviewInvertedColor(NSColor.whiteColor) : shown' in method.group(1),
      'the Preview tells its paper as the luminosity filter shows it when its pages are shown dark')
check(method and re.search(r'self\.backgroundColor.*?\[colors addObject:inverted \? TSPreviewInvertedColor\(backdrop\) : backdrop\]', method.group(1), re.S),
      'the Preview tells the backdrop between its pages too')
# The outlines of the page boxes (Preview › Page Box) are redrawn with the pages: their colors follow the paper.
check(re.search(r'self\.previewPaperColor = paper;\s*TSRedrawPreviewPages\(self\);\s*(?:\[\[TSPageBoxOutlineView outlineViewOfView:self\] setNeedsDisplay:YES\];\s*|\[TSPageBoxOutlineView redrawInView:self\];\s*)?\[NSNotificationCenter\.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification', pdf),
      'the Preview says when its paper changes')
color = text['TSDocument-Color.m']
check(re.search(r'\[textView2 setBackgroundColor: myBackgroundColor\];\s*self\.sourceThemeBackgroundColor = myBackgroundColor;\s*\[NSNotificationCenter\.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification', color),
      'a change of theme keeps the background of the source and says so')
tv = text['TSTextView.m']
check(re.search(r'@interface TSTextView \(\) <[^>]*TSSplitDividerColors', tv), 'the source tells the divider its colors')
check('    NSColor *color = self.document.sourceThemeBackgroundColor ?: self.backgroundColor;\n' in tv,
      'the source tells the background of its theme, not a flash of the background')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewSplitDivider.h"
#import "TSPreviewAppearance.h"
#import <objc/runtime.h>
static int failures, checks;
static void Check(BOOL ok, NSString *name) { checks++; if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }

@interface Part : NSView <TSSplitDividerColors>
@property (strong) NSColor *color;
@property (strong) NSArray<NSColor *> *more;
@end
@implementation Part
- (void)drawRect:(NSRect)r { [self.color setFill]; NSRectFill(self.bounds); }
- (NSArray<NSColor *> *)splitDividerBackgroundColors { return [@[self.color] arrayByAddingObjectsFromArray:self.more ?: @[]]; }
@end

// A Preview with the production -splitDividerBackgroundColors.
@interface PreviewPart : PDFView <TSSplitDividerColors>
@property (strong) NSColor *previewPaperColor;
@property NSInteger mode;
@end
@implementation PreviewPart
- (NSInteger)previewAppearanceMode { return self.mode; }
@@PREVIEW_COLORS@@
@end

// A split view that still tells its old safe area for a while, as the single window does when the window
// tells of its new content layout rectangle before its views take the new safe area.
@interface LaggingSplitView : NSSplitView
@property BOOL lagging;
@property NSEdgeInsets told;
@end
@implementation LaggingSplitView
- (NSEdgeInsets)safeAreaInsets { return self.lagging ? self.told : [super safeAreaInsets]; }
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
    NSRect band = Band(split);
    // The mark reaches into the parts by the radius of their rounded corners.
    band = split.isVertical ? NSInsetRect(band, -10, 0) : NSInsetRect(band, 0, -10);
    return mark && !mark.isHidden && NSEqualRects(mark.frame, band);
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

static NSColor *Gray(int g) { return [NSColor colorWithSRGBRed:g / 255.0 green:g / 255.0 blue:g / 255.0 alpha:1]; }
// The smallest contrast of a color with any of colors.
static double Nearest(NSColor *c, NSArray<NSColor *> *colors)
{
    double n = 99;
    for (NSColor *o in colors) n = MIN(n, Contrast(c, o));
    return n;
}
// Drawn into an sRGB bitmap and read back as raw pixels, so that what is compared is what was drawn.
static NSBitmapImageRep *Snapshot(NSView *view)
{
    NSBitmapImageRep *rep = [[view bitmapImageRepForCachingDisplayInRect:view.bounds] bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}
static NSColor *Pixel(NSBitmapImageRep *rep, NSView *view, NSPoint p)
{
    NSUInteger px[5] = {0, 0, 0, 255, 255};
    CGFloat sx = rep.pixelsWide / NSWidth(view.bounds), sy = rep.pixelsHigh / NSHeight(view.bounds);
    [rep getPixel:px atX:(NSInteger)floor(p.x * sx) y:(NSInteger)floor((NSHeight(view.bounds) - p.y) * sy)];
    return [NSColor colorWithSRGBRed:px[0] / 255.0 green:px[1] / 255.0 blue:px[2] / 255.0 alpha:1];
}
static BOOL Same(NSColor *a, NSColor *b)
{
    a = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; b = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return fabs(a.redComponent - b.redComponent) <= 2.5 / 255 && fabs(a.greenComponent - b.greenComponent) <= 2.5 / 255 && fabs(a.blueComponent - b.blueComponent) <= 2.5 / 255;
}

// How often a mark is asked to be drawn again.
static int redisplays;
static void CountRedisplays(void)
{
    IMP original = [NSView instanceMethodForSelector:@selector(setNeedsDisplay:)];
    class_addMethod(TSSplitDividerMark.class, @selector(setNeedsDisplay:), imp_implementationWithBlock(^(NSView *view, BOOL flag) {
        if (flag) redisplays++;
        ((void (*)(id, SEL, BOOL))original)(view, @selector(setNeedsDisplay:), flag);
    }), "v@:c");
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    CountRedisplays();

    // The band for every gray, every pair of grays and a page with its backdrop: at least 1.5:1 from
    // every color when some gray can be, else as far as the best gray; darker than every color where a
    // gray 1.5:1 darker exists, and then no darker than that; the grip 3:1 from the band.
    {
        NSMutableArray<NSColor *> *grays = [NSMutableArray array];
        for (int g = 0; g <= 255; g++) [grays addObject:Gray(g)];
        int far = 0, darker = 0, subtle = 0, grip = 0, sets = 0;
        double worstFar = 99;
        NSMutableArray<NSArray<NSColor *> *> *cases = [NSMutableArray array];
        for (int a = 0; a <= 255; a++) [cases addObject:@[Gray(a)]];
        for (int a = 0; a <= 255; a += 3) for (int b = a; b <= 255; b += 3) [cases addObject:@[Gray(a), Gray(b)]];
        [cases addObject:@[NSColor.whiteColor, Gray(246)]];
        [cases addObject:@[NSColor.whiteColor, Gray(45), Gray(74)]];
        [cases addObject:@[[NSColor colorWithSRGBRed:1 green:244 / 255.0 blue:196 / 255.0 alpha:1], Gray(52), [NSColor colorWithSRGBRed:30 / 255.0 green:42 / 255.0 blue:68 / 255.0 alpha:1]]];
        for (NSArray<NSColor *> *colors in cases) {
            sets++;
            NSColor *band = [TSSplitDividerMark bandColorBesideColors:colors];
            double got = Nearest(band, colors), best = 0;
            for (NSColor *g in grays) best = MAX(best, Nearest(g, colors));
            if (got >= MIN(1.49, best - 0.03)) far++;
            else worstFar = MIN(worstFar, got);
            double lowest = 1;
            for (NSColor *c in colors) lowest = MIN(lowest, Lum(c));
            if ((lowest + 0.05) / 1.5 - 0.05 >= 0.002) {
                if (Lum(band) < lowest) darker++;
                if (Nearest(band, colors) <= 1.6) subtle++;
            } else { darker++; subtle++; }
        }
        for (NSColor *g in grays) if (Contrast([TSSplitDividerMark gripColorOnBand:g], g) >= 2.95) grip++;
        Check(far == sets, [NSString stringWithFormat:@"the band is 1.5:1 from every color the parts show, or as far as any gray (%d of %d, worst %.2f)", far, sets, worstFar]);
        Check(darker == sets, [NSString stringWithFormat:@"the band is darker than every color where a gray can be (%d of %d)", darker, sets]);
        Check(subtle == sets, [NSString stringWithFormat:@"the band is no darker than it needs to be (%d of %d)", subtle, sets]);
        Check(grip == 256, [NSString stringWithFormat:@"the grip stands 3:1 from a band of any gray (%d of 256)", grip]);
        // Lighter than the band where a gray 3:1 lighter exists, as on the dark band of Split View; else darker (#114).
        int way = 0;
        for (NSColor *g in grays) {
            BOOL room = (Lum(g) + 0.05) * 3 <= 1.05 - 0.002;
            if (room ? Lum([TSSplitDividerMark gripColorOnBand:g]) > Lum(g) : Lum([TSSplitDividerMark gripColorOnBand:g]) < Lum(g)) way++;
        }
        Check(way == 256, [NSString stringWithFormat:@"the grip is lighter than a dark band and darker than a light one (%d of 256)", way]);
        Check(Lum([TSSplitDividerMark gripColorOnBand:Gray(120)]) > Lum(Gray(120)) && Lum([TSSplitDividerMark gripColorOnBand:Gray(210)]) < Lum(Gray(210)),
              @"the grip is light on the band beside a Preview and dark on the band of a source alone");
    }
    // In a dark window whose parts are all light, the band is of the window's color (#124); beside a dark part,
    // and in a light window, it is the gray above.
    {
        NSAppearance *darkLook = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua], *lightLook = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        __block NSColor *window = nil;
        [darkLook performAsCurrentDrawingAppearance:^{ window = [NSColor.windowBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; }];
        NSColor *cream = [NSColor colorWithSRGBRed:243 / 255.0 green:242 / 255.0 blue:219 / 255.0 alpha:1];
        NSArray<NSColor *> *light = @[cream, NSColor.whiteColor, Gray(230)];
        Check(Same([TSSplitDividerMark bandColorBesideColors:light inAppearance:darkLook], window) && Lum(window) < 0.05,
              @"the band beside light parts in a dark window is of the color of the window");
        Check(Same([TSSplitDividerMark bandColorBesideColors:light inAppearance:lightLook], [TSSplitDividerMark bandColorBesideColors:light]),
              @"the band beside light parts in a light window is a gray");
        int kept = 0, apart = 0, sets = 0;
        for (int a = 0; a <= 255; a += 5) for (int b = 0; b <= 255; b += 5) {
            NSArray<NSColor *> *colors = @[Gray(a), Gray(b)];
            NSColor *band = [TSSplitDividerMark bandColorBesideColors:colors inAppearance:darkLook], *gray = [TSSplitDividerMark bandColorBesideColors:colors];
            BOOL allLight = Lum(Gray(MIN(a, b))) > Lum(window) && Contrast(Gray(MIN(a, b)), window) >= 1.5;
            sets++;
            if (Same(band, allLight ? window : gray)) kept++;
            if (Nearest(band, colors) >= MIN(1.45, Nearest(gray, colors) - 0.03)) apart++;
        }
        Check(kept == sets, [NSString stringWithFormat:@"in a dark window the band is of the window's color only where every part is lighter (%d of %d)", kept, sets]);
        Check(apart == sets, [NSString stringWithFormat:@"in a dark window the band stays apart from the parts (%d of %d)", apart, sets]);
    }
    // The Preview tells its paper and the backdrop between its pages as they are drawn, in light and dark
    // windows with the pages shown light, dark or as the system: the backdrop as its pixels when the pages
    // are shown light, and both dark through the luminosity filter when the pages are shown dark.
    {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 400) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        PreviewPart *preview = [[PreviewPart alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
        window.contentView = preview;
        NSImage *white = [NSImage imageWithSize:NSMakeSize(100, 100) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [NSColor.whiteColor setFill]; NSRectFill(r); return YES; }];
        PDFDocument *document = [[PDFDocument alloc] init];
        [document insertPage:[[PDFPage alloc] initWithImage:white] atIndex:0];
        preview.document = document;
        preview.displayMode = kPDFDisplaySinglePage;
        preview.autoScales = NO;
        preview.scaleFactor = 0.5;
        int shownLight = 0, light = 0, shownDark = 0, dark = 0;
        for (NSString *system in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua])
            for (NSNumber *mode in @[@(TSPreviewAppearanceLight), @(TSPreviewAppearanceDark), @(TSPreviewAppearanceSystem)]) {
                NSApp.appearance = window.appearance = [NSAppearance appearanceNamed:system];
                BOOL inverted = TSPreviewShouldInvert(mode.integerValue, NSApp.effectiveAppearance);
                preview.mode = mode.integerValue;
                TSApplyPreviewInversion(preview.documentView.enclosingScrollView, inverted);
                [preview layoutSubtreeIfNeeded];
                NSArray<NSColor *> *colors = [preview splitDividerBackgroundColors];
                if (!inverted) {
                    light++;
                    NSColor *gutter = Pixel(Snapshot(preview), preview, NSMakePoint(8, 392));
                    if (colors.count == 2 && Same(colors[0], NSColor.whiteColor) && Same(colors[1], gutter)) shownLight++;
                    else printf("note: %s mode %ld: told %s, gutter drawn %s\n", system.UTF8String, (long)mode.integerValue,
                                colors.description.UTF8String, gutter.description.UTF8String);
                } else {
                    dark++;
                    if (colors.count == 2 && Lum(colors[0]) < 0.05 && Lum(colors[1]) < 0.12) shownDark++;
                }
            }
        // In full screen the backdrop of pages shown light stays on the dark window, drawn as a material a
        // little darker than its color: the Preview tells a dark backdrop, and the band chosen from what it
        // tells is apart from the paper and from the backdrop as drawn. Out of full screen, as before.
        for (NSString *system in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            NSApp.appearance = [NSAppearance appearanceNamed:system];
            preview.mode = TSPreviewAppearanceLight;
            TSPreviewUseDarkFullScreenChrome(window, YES);
            TSApplyPreviewInversion(preview.documentView.enclosingScrollView, NO);
            [preview layoutSubtreeIfNeeded];
            NSArray<NSColor *> *colors = [preview splitDividerBackgroundColors];
            NSColor *gutter = Pixel(Snapshot(preview), preview, NSMakePoint(8, 392));
            NSColor *band = [TSSplitDividerMark bandColorBesideColors:colors];
            Check(colors.count == 2 && Same(colors[0], NSColor.whiteColor) && Lum(colors[1]) < 0.05 && Lum(gutter) < 0.05
                  && Contrast(band, gutter) >= 1.49 && Contrast(band, NSColor.whiteColor) >= 1.49,
                  [NSString stringWithFormat:@"%@: in full screen the band is apart from the paper and the dark backdrop as drawn", system]);
            TSPreviewUseDarkFullScreenChrome(window, NO);
            window.appearance = [NSAppearance appearanceNamed:system];
            TSApplyPreviewInversion(preview.documentView.enclosingScrollView, NO);
            [preview layoutSubtreeIfNeeded];
            colors = [preview splitDividerBackgroundColors];
            gutter = Pixel(Snapshot(preview), preview, NSMakePoint(8, 392));
            Check(colors.count == 2 && Same(colors[1], gutter),
                  [NSString stringWithFormat:@"%@: out of full screen the Preview tells the backdrop as drawn again", system]);
        }
        NSApp.appearance = nil;
        Check(light == 3 && shownLight == light, [NSString stringWithFormat:@"the Preview tells its paper and the backdrop drawn around its pages when they are shown light (%d of %d)", shownLight, light]);
        Check(dark == 3 && shownDark == dark, [NSString stringWithFormat:@"the Preview tells its paper and backdrop as they are shown dark (%d of %d)", shownDark, dark]);
        [window close];
    }

    // A part folded nearly away draws nothing of the divider outside the split view, such as on the status
    // bar beside the source.
    for (NSNumber *vertical in @[@NO, @YES]) {
        BOOL v = vertical.boolValue;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 600)];
        window.contentView = container;
        Part *bar = [[Part alloc] initWithFrame:v ? NSMakeRect(672, 0, 28, 600) : NSMakeRect(0, 0, 700, 28)];
        bar.color = Gray(90);
        [container addSubview:bar];
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:v ? NSMakeRect(0, 0, 672, 600) : NSMakeRect(0, 28, 700, 572)];
        split.vertical = v;
        split.dividerStyle = NSSplitViewDividerStyleThick;
        Part *one = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)], *two = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
        one.color = two.color = NSColor.whiteColor;
        [split addSubview:one]; [split addSubview:two];
        [container addSubview:split];
        [split adjustSubviews];
        TSPreviewSplitDivider *divider = [[TSPreviewSplitDivider alloc] initWithSplitView:split];
        CGFloat length = v ? NSWidth(split.bounds) : NSHeight(split.bounds);
        [split setPosition:length - split.dividerThickness - 3 ofDividerAtIndex:0];
        NSBitmapImageRep *bitmap = Snapshot(container);
        int outside = 0, kept = 0;
        for (CGFloat a = 0.5; a < 12; a += 1)
            for (CGFloat c = 0.5; c < 10; c += 1)
                for (int end = 0; end < 2; end++) {
                    CGFloat along = end ? (v ? 600 : 700) - a : a;
                    NSPoint p = v ? NSMakePoint(672 + c, along) : NSMakePoint(along, 28 - c);
                    outside++;
                    if (Same(Pixel(bitmap, container, p), Gray(90))) kept++;
                }
        Check(!MarkOf(split).isHidden && kept == outside, [NSString stringWithFormat:@"%@: a part folded nearly away leaves the view beside the split view as it was (%d of %d)",
                                                           v ? @"side by side" : @"top and bottom", kept, outside]);
        divider = nil;
        [window close];
    }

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

        // Drawn: the band in the gray chosen for the colors the parts tell, the grip on it, the corners of the
        // parts rounded off at both ends of the divider and the edges straight beyond them. Text views tell
        // their background. A change of the colors told is drawn when a source or a Preview says so.
        for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            BOOL dark = appearance == NSAppearanceNameDarkAqua;
            window.appearance = [NSAppearance appearanceNamed:appearance];
            NSString *name = [NSString stringWithFormat:@"%@, %@", kind, dark ? @"dark" : @"light"];
            int drawn = 0, gripDrawn = 0, corners = 0, straight = 0, read = 0, total = 0;
            NSArray *pairs = @[@[Gray(255), Gray(255)], @[Gray(255), Gray(45)], @[Gray(30), Gray(30)], @[Gray(0), Gray(0)],
                               @[Gray(200), Gray(120)], @[[NSColor colorWithSRGBRed:1 green:244 / 255.0 blue:196 / 255.0 alpha:1], Gray(52)]];
            for (NSArray<NSColor *> *pair in pairs) {
                total++;
                one.color = pair[0]; two.color = pair[1]; one.more = @[Gray(246)]; two.more = nil;
                [window.contentView layoutSubtreeIfNeeded];
                NSBitmapImageRep *bitmap = Snapshot(container);
                NSRect b = Band(split);
                CGFloat along = v ? NSHeight(b) : NSWidth(b), across = v ? NSWidth(b) : NSHeight(b);
                NSPoint (^at)(CGFloat, CGFloat) = ^NSPoint(CGFloat a, CGFloat c) {
                    return v ? NSMakePoint(NSMinX(b) + c, NSMinY(b) + a) : NSMakePoint(NSMinX(b) + a, NSMinY(b) + c);
                };
                NSColor *band = [TSSplitDividerMark bandColorBesideColors:@[pair[0], Gray(246), pair[1]] inAppearance:window.effectiveAppearance];
                if (Same(Pixel(bitmap, container, at(along / 5, across / 2)), band)) drawn++;
                if (Same(Pixel(bitmap, container, at(along / 2, across / 2)), [TSSplitDividerMark gripColorOnBand:band])
                    && Same(Pixel(bitmap, container, at(along / 2 - 20, across / 2)), [TSSplitDividerMark gripColorOnBand:band])) gripDrawn++;
                // The parts beside the divider read back as drawn.
                NSColor *before = Pixel(bitmap, container, at(along / 5, -30)), *after = Pixel(bitmap, container, at(along / 5, across + 30));
                if ((Same(before, pair[0]) && Same(after, pair[1])) || (Same(before, pair[1]) && Same(after, pair[0]))) read++;
                // At each end, the corner of each part is the band's; ten points along, the part again.
                BOOL round = YES, flat = YES;
                for (int end = 0; end < 2; end++)
                    for (int side = 0; side < 2; side++) {
                        CGFloat a = end ? along - 1 : 1, c = side ? across + 1 : -1;
                        if (!Same(Pixel(bitmap, container, at(a, c)), band)) round = NO;
                        CGFloat a2 = end ? along - 14 : 14;
                        NSColor *part = Pixel(bitmap, container, at(along / 5, side ? across + 30 : -30));
                        if (!Same(Pixel(bitmap, container, at(a2, side ? across + 1 : -1)), part)) flat = NO;
                    }
                if (round) corners++;
                if (flat) straight++;
            }
            Check(read == total, [name stringByAppendingString:@": the parts read back in the colors they were drawn in"]);
            Check(drawn == total, [NSString stringWithFormat:@"%@: the band is drawn in the gray for the colors the parts tell (%d of %d)", name, drawn, total]);
            Check(gripDrawn == total, [NSString stringWithFormat:@"%@: a grip about 44 points long in the gray for the band (%d of %d)", name, gripDrawn, total]);
            Check(corners == total, [NSString stringWithFormat:@"%@: the corners of the parts are rounded off at both ends (%d of %d)", name, corners, total]);
            Check(straight == total, [NSString stringWithFormat:@"%@: the edges of the parts are straight beyond the corners (%d of %d)", name, straight, total]);

            // A part that is a text view in a scroll view tells its background.
            NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:two.frame];
            NSTextView *text = [[NSTextView alloc] initWithFrame:scroll.bounds];
            text.backgroundColor = Gray(200); scroll.documentView = text;
            one.color = Gray(10); one.more = nil;
            [split replaceSubview:two with:scroll]; [split adjustSubviews];
            NSBitmapImageRep *bitmap = Snapshot(container);
            NSRect b = Band(split);
            NSPoint mid = v ? NSMakePoint(NSMidX(b), NSMinY(b) + NSHeight(b) / 5) : NSMakePoint(NSMinX(b) + NSWidth(b) / 5, NSMidY(b));
            Check(Same(Pixel(bitmap, container, mid), [TSSplitDividerMark bandColorBesideColors:@[Gray(10), Gray(200)]]) &&
                  !Same([TSSplitDividerMark bandColorBesideColors:@[Gray(10), Gray(200)]], [TSSplitDividerMark bandColorBesideColors:@[Gray(10)]]),
                  [name stringByAppendingString:@": the band is set apart from the background of a text view"]);
            [split replaceSubview:scroll with:two]; [split adjustSubviews];

            // Told of a change, the mark is drawn again.
            int before = redisplays;
            [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:nil];
            Check(redisplays > before, [name stringByAppendingString:@": the mark is drawn again when the colors of a part change"]);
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
    // In a window whose content runs under the toolbar, the divider of parts side by side starts below
    // the toolbar, with its rounded corners there, so that none of it shows through the title bar and the
    // toolbar; parts one above the other keep the mark across the whole width (#93).
    for (NSNumber *vertical in @[@YES, @NO]) {
        BOOL v = vertical.boolValue;
        NSString *kind = v ? @"side by side" : @"top and bottom";
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
                                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSSplitDividerMarkTest"];
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 600)];
        window.contentView = container;
        LaggingSplitView *split = [[LaggingSplitView alloc] initWithFrame:container.bounds];
        split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        split.vertical = v;
        split.dividerStyle = NSSplitViewDividerStyleThick;
        Part *one = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)], *two = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
        one.color = two.color = NSColor.whiteColor;
        [split addSubview:one]; [split addSubview:two];
        [container addSubview:split];
        [split adjustSubviews];
        [container layoutSubtreeIfNeeded];
        TSPreviewSplitDivider *divider = [[TSPreviewSplitDivider alloc] initWithSplitView:split];
        [split setPosition:(v ? 320 : 300) ofDividerAtIndex:0];
        CGFloat top = split.safeAreaInsets.top;
        TSSplitDividerMark *mark = MarkOf(split);
        NSRect b = Band(split);
        Check(top > 10, [NSString stringWithFormat:@"%@: the content runs under a toolbar %.0f points high", kind, top]);
        if (v) {
            NSRect expected = NSMakeRect(NSMinX(b) - 10, NSMinY(b), NSWidth(b) + 20, NSHeight(b) - top);
            Check(mark && !mark.isHidden && NSEqualRects(mark.frame, expected),
                  [NSString stringWithFormat:@"%@: the mark starts below the toolbar (%@, not %@)", kind, NSStringFromRect(mark.frame), NSStringFromRect(expected)]);
            // The rounded corners are just below the toolbar, and nothing of the band is under it.
            NSColor *band = [TSSplitDividerMark bandColorBesideColors:@[NSColor.whiteColor, NSColor.whiteColor] inAppearance:window.effectiveAppearance];
            NSBitmapImageRep *bitmap = Snapshot(container);
            CGFloat below = NSMaxY(b) - top;
            Check(Same(Pixel(bitmap, container, NSMakePoint(NSMinX(b) - 1, below - 1)), band) &&
                  Same(Pixel(bitmap, container, NSMakePoint(NSMaxX(b) + 1, below - 1)), band) &&
                  Same(Pixel(bitmap, container, NSMakePoint(NSMinX(b) - 1, below - 14)), NSColor.whiteColor),
                  [kind stringByAppendingString:@": the corners of the parts are rounded off just below the toolbar"]);
            int under = 0, clear = 0;
            for (CGFloat y = below + 1; y < NSMaxY(b); y += 2)
                for (CGFloat x = NSMinX(b) - 9.5; x < NSMaxX(b) + 10; x += 2) {
                    under++;
                    if (!Same(Pixel(bitmap, container, NSMakePoint(x, y)), band)) clear++;
                }
            Check(under > 0 && clear == under, [NSString stringWithFormat:@"%@: nothing of the band under the toolbar (%d of %d)", kind, clear, under]);
            // It keeps below the toolbar as the divider moves and the window changes its size.
            [split setPosition:200 ofDividerAtIndex:0];
            [window setContentSize:NSMakeSize(760, 650)];
            [container layoutSubtreeIfNeeded];
            b = Band(split);
            Check(NSEqualRects(MarkOf(split).frame, NSMakeRect(NSMinX(b) - 10, NSMinY(b), NSWidth(b) + 20, NSHeight(b) - split.safeAreaInsets.top)),
                  [kind stringByAppendingString:@": the mark keeps below the toolbar as the divider and the window change"]);
            // Showing or hiding the toolbar changes the band under it with no change of any frame: the mark
            // follows at once, both ways.
            int followed = 0, toggles = 0;
            CGFloat before = split.safeAreaInsets.top;
            for (NSNumber *shown in @[@NO, @YES, @NO, @YES]) {
                toggles++;
                window.toolbar.visible = shown.boolValue;
                [window layoutIfNeeded];
                b = Band(split);
                if (NSEqualRects(MarkOf(split).frame, NSMakeRect(NSMinX(b) - 10, NSMinY(b), NSWidth(b) + 20, NSHeight(b) - split.safeAreaInsets.top))
                    && !MarkOf(split).isHidden)
                    followed++;
                if (!shown.boolValue && !(split.safeAreaInsets.top < before))
                    followed = -99;
            }
            Check(followed == toggles, [NSString stringWithFormat:@"%@: the mark follows when the toolbar is hidden and shown (%d of %d)", kind, followed, toggles]);
            // When the split view still tells its old safe area as the window tells of the change, the mark
            // is placed again once the window has been laid out, both ways.
            int settled = 0;
            for (NSNumber *shown in @[@NO, @YES]) {
                split.told = split.safeAreaInsets;
                split.lagging = YES;
                window.toolbar.visible = shown.boolValue;
                split.lagging = NO;
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
                b = Band(split);
                if (NSEqualRects(MarkOf(split).frame, NSMakeRect(NSMinX(b) - 10, NSMinY(b), NSWidth(b) + 20, NSHeight(b) - split.safeAreaInsets.top))
                    && split.told.top != split.safeAreaInsets.top)
                    settled++;
            }
            Check(settled == 2, [NSString stringWithFormat:@"%@: the mark is placed again once the window has taken the new safe area (%d of 2)", kind, settled]);
        } else {
            Check(Over(split), [kind stringByAppendingString:@": the mark lies across the whole width"]);
        }
        divider = nil;
        [window close];
    }
    // A mark taken away with its divider while the window still has to be laid out after the toolbar
    // changed is not put back.
    {
        TSSplitDividerMark *gone = nil;
        NSWindow *keptWindow = nil;
        NSSplitView *keptSplit = nil;
        @autoreleasepool {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
                                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                                                             backing:NSBackingStoreBuffered defer:NO];
            window.releasedWhenClosed = NO;
            window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSSplitDividerMarkGoneTest"];
            NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 600)];
            window.contentView = container;
            NSSplitView *split = [[NSSplitView alloc] initWithFrame:container.bounds];
            split.vertical = YES;
            split.dividerStyle = NSSplitViewDividerStyleThick;
            Part *one = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)], *two = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
            one.color = two.color = NSColor.whiteColor;
            [split addSubview:one]; [split addSubview:two];
            [container addSubview:split];
            [split adjustSubviews];
            TSPreviewSplitDivider *divider = [[TSPreviewSplitDivider alloc] initWithSplitView:split];
            [split setPosition:320 ofDividerAtIndex:0];
            gone = MarkOf(split);
            window.toolbar.visible = NO;
            divider = nil;
            keptWindow = window;
            keptSplit = split;
        }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        Check(gone != nil && gone.superview == nil && MarkOf(keptSplit) == nil,
              @"a mark taken away with its divider is not put back after the toolbar changes");
        [keptWindow close];
    }
    // Every divider in a window is of one gray (#114): a source split inside the single window, beside a
    // Preview of a darker backdrop, has the band of the vertical divider between them.
    for (NSNumber *nested in @[@NO, @YES]) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 600) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
        window.contentView = container;
        NSSplitView *sides = [[NSSplitView alloc] initWithFrame:container.bounds];
        sides.vertical = YES;
        sides.dividerStyle = NSSplitViewDividerStyleThick;
        NSView *sourceSide = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 600)];
        Part *preview = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 400, 600)];
        preview.color = NSColor.whiteColor; preview.more = @[Gray(170)];
        NSSplitView *source = [[NSSplitView alloc] initWithFrame:sourceSide.bounds];
        source.dividerStyle = NSSplitViewDividerStyleThick;
        Part *top = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)], *bottom = [[Part alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        top.color = bottom.color = NSColor.whiteColor;
        [source addSubview:top]; [source addSubview:bottom];
        [sourceSide addSubview:source];
        if (nested.boolValue) {
            [sides addSubview:sourceSide]; [sides addSubview:preview];
            [container addSubview:sides];
            [sides adjustSubviews];
        } else
            [container addSubview:sourceSide];
        [source adjustSubviews];
        TSPreviewSplitDivider *divider = [[TSPreviewSplitDivider alloc] initWithSplitView:source];
        TSPreviewSplitDivider *outer = nested.boolValue ? [[TSPreviewSplitDivider alloc] initWithSplitView:sides] : nil;
        [source setPosition:300 ofDividerAtIndex:0];
        NSColor *window1 = [TSSplitDividerMark bandColorBesideColors:@[NSColor.whiteColor, NSColor.whiteColor, Gray(170)]];
        NSColor *own = [TSSplitDividerMark bandColorBesideColors:@[NSColor.whiteColor, NSColor.whiteColor]];
        NSRect b = [container convertRect:Band(source) fromView:source.superview];
        NSPoint at = NSMakePoint(NSMinX(b) + NSWidth(b) / 5, NSMidY(b));
        NSBitmapImageRep *bitmap = Snapshot(container);
        if (nested.boolValue) {
            NSRect v = Band(sides);
            Check(Same(Pixel(bitmap, container, at), window1) && !Same(window1, own),
                  @"in the single window the band of the split source is set apart from the Preview's colors too");
            Check(Same(Pixel(bitmap, container, NSMakePoint(NSMidX(v), NSMinY(v) + NSHeight(v) / 5)), Pixel(bitmap, container, at)),
                  @"in the single window the split source and the divider beside the Preview are of one gray");
            // The Preview folded away, as the single window's divider does and tells: the band of the source
            // is its own again.
            int before = redisplays;
            preview.hidden = YES;
            [sides adjustSubviews];
            [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:sides];
            Check(redisplays > before, @"the mark of a split inside a split is drawn again when a side folds");
            bitmap = Snapshot(container);
            b = [container convertRect:Band(source) fromView:source.superview];
            at = NSMakePoint(NSMinX(b) + NSWidth(b) / 5, NSMidY(b));
            Check(Same(Pixel(bitmap, container, at), own), @"with the Preview folded away the band of the source is set apart from the source only");
        } else
            Check(Same(Pixel(bitmap, container, at), own), @"a split source in a window of its own has the band of its own colors");
        divider = nil; outer = nil;
        [window close];
    }
    if (failures) return 1;
    printf("PASS: %d checks\n", checks);
    return 0;
}}
'''

with tempfile.TemporaryDirectory(prefix='texshop-split-divider-mark-') as tmp:
    tmp = Path(tmp)
    preview = re.search(r'- \(NSArray<NSColor \*> \*\)splitDividerBackgroundColors\n\{.*?\n\}\n', text['MyPDFKitView.m'], re.S)
    (tmp / 'probe.m').write_text(program.replace('@@PREVIEW_COLORS@@', preview.group(0) if preview else ''), encoding='latin1')
    (tmp / 'TSPreviewAppearance.h').write_text(text['TSPreviewAppearance.h'], encoding='latin1')
    (tmp / 'TSPreviewSplitDivider.m').write_text(text['TSPreviewSplitDivider.m'], encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', '-I', str(tmp), *include_args(root),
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
