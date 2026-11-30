#!/usr/bin/env python3
"""The band over the Preview of the single window (macOS 26 and later, #74).

AppKit blurs the Preview's part of the band of the single window like a column of
Mail, and its blur stops above the bottom of the band. TeXShop puts its own blur under
AppKit's, as high as the band. In full screen AppKit's blur over the Preview hangs 16
points below the band; TeXShop then paints the band in the window's color over all
the views of the scroll view, as the band over the source looks, without looking for
AppKit's blur by the name of its class. A Preview of a window of its own gets nothing.

The windows are never ordered on screen; full screen is the style mask of a stand-in
window. The test also checks that the Preview code no longer finds AppKit's or PDFKit's
views by the names of their classes or replaces their methods.
"""
import argparse, os, re, subprocess, tempfile
from pathlib import Path
from source_tree import include_args

MUTATIONS = {
    # The band stays under AppKit's blur in full screen: the blur shows below the band.
    'full-screen-under-blur': ('    BOOL fullScreen = wanted && (scroll.window.styleMask & NSWindowStyleMaskFullScreen);\n',
                               '    BOOL fullScreen = NO;\n'),
    # The band over the blur in full screen is a blur itself, not the window's color.
    'full-screen-blurred': ('    ground.material = fullScreen ? NSVisualEffectMaterialWindowBackground : NSVisualEffectMaterialTitlebar;\n',
                            '    ground.material = NSVisualEffectMaterialTitlebar;\n'),
    # The band is laid over the blur outside full screen too, and the pages lose AppKit's blur.
    'over-blur-always': ('    if (fullScreen) {\n        if (subviews.lastObject != ground)',
                         '    if ((1)) {\n        if (subviews.lastObject != ground)'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
keeper = (root / 'Sources/Preview/TSPreviewScrollerKeeper.m').read_text(encoding='utf-8')
appearance = (root / 'Sources/Preview/TSPreviewAppearance.h').read_text(encoding='utf-8')
overlay = (root / 'Sources/Preview/TSPreviewPageOverlay.m').read_text(encoding='utf-8')

# The Preview code leaves AppKit's and PDFKit's classes alone.
for name, text in (('TSPreviewScrollerKeeper.m', keeper), ('TSPreviewAppearance.h', appearance),
                   ('TSPreviewPageOverlay.m', overlay)):
    for banned in ('NSScrollPocket', 'class_replaceMethod', 'method_setImplementation', 'imp_implementationWithBlock',
                   'didAddSubview', 'containsString:@"Page"', 'containsString:@"Tile"', 'containsString:@"Pocket"',
                   'SelectionEffect', 'screenBlendMode'):
        assert banned not in text, '%s still uses %s' % (name, banned)
    assert not re.search(r'NSStringFromClass\(\w+\.class\)', text), name + ' still looks at the names of classes'

if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert keeper.count(old) == 1, args.mutation
    keeper = keeper.replace(old, new, 1)

program = r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewScrollerKeeper.h"
static int checks;
static void check(BOOL ok, NSString *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
    checks++;
}
// The window that shows the source and the Preview, as the keeper knows it by its class.
@interface TSFullSplitWindow : NSWindow
@property BOOL inFullScreen;
@end
@implementation TSFullSplitWindow
- (NSWindowStyleMask)styleMask { return super.styleMask | (self.inFullScreen ? NSWindowStyleMaskFullScreen : 0); }
@end
static PDFDocument *Document(void) {
    PDFDocument *document = [PDFDocument new];
    for (int i = 0; i < 3; i++) [document insertPage:[[PDFPage alloc] init] atIndex:i];
    return document;
}
static void Pump(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
static NSVisualEffectView *Ground(NSScrollView *scroll) {
    for (NSView *subview in scroll.subviews)
        if ([subview isKindOfClass:NSVisualEffectView.class] && !subview.hidden) return (NSVisualEffectView *)subview;
    return nil;
}
static PDFView *Preview(Class windowClass, NSWindow **out) {
    NSWindow *window = [[windowClass alloc] initWithContentRect:NSMakeRect(0, 0, 700, 520)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    window.toolbarStyle = NSWindowToolbarStyleUnified;
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSPreviewBandGroundTest"];
    PDFView *pdf = [[PDFView alloc] initWithFrame:window.contentView.bounds];
    pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [window.contentView addSubview:pdf];
    pdf.document = Document();
    [window layoutIfNeeded];
    [TSPreviewScrollerKeeper installInView:pdf];
    TSPreviewViewDidLayout(pdf);
    Pump();
    *out = window;
    return pdf;
}
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        if (@available(macOS 26.0, *)) {} else { printf("SKIP: the band of the single window comes with macOS 26\n"); return 0; }
        NSWindow *plainWindow = nil;
        PDFView *plain = Preview(NSWindow.class, &plainWindow);
        check(plainWindow.contentView.safeAreaInsets.top > 20, @"the window runs its content under a band");
        check(Ground(plain.documentView.enclosingScrollView) == nil, @"a Preview of a window of its own has no band of TeXShop");

        NSWindow *window = nil;
        PDFView *pdf = Preview(TSFullSplitWindow.class, &window);
        NSScrollView *scroll = pdf.documentView.enclosingScrollView;
        CGFloat band = window.contentView.safeAreaInsets.top;
        NSVisualEffectView *ground = Ground(scroll);
        check(ground != nil, @"the Preview of the single window has a band of TeXShop");
        NSUInteger clipAt = [scroll.subviews indexOfObjectIdenticalTo:scroll.contentView];
        check(clipAt != NSNotFound && clipAt + 1 < scroll.subviews.count && scroll.subviews[clipAt + 1] == ground,
              @"outside full screen the band lies right above the pages, under AppKit's blur");
        check(ground.material == NSVisualEffectMaterialTitlebar, @"outside full screen the band is a blur");
        check(fabs(NSHeight(ground.frame) - band) < 0.5, @"the band is as high as the band of the toolbar");
        for (NSView *subview in scroll.subviews)
            check(!subview.hidden || subview == ground || [subview isKindOfClass:NSScroller.class] ||
                  subview == objc_getAssociatedObject(scroll, sel_getUid("tsPreviewGutter")) || [subview.className hasPrefix:@"TS"],
                  @"no view of AppKit is hidden");

        ((TSFullSplitWindow *)window).inFullScreen = YES;
        TSPreviewViewDidLayout(pdf);
        Pump();
        ground = Ground(scroll);
        check(ground != nil && scroll.subviews.lastObject == ground, @"in full screen the band lies over all the views of the scroll view");
        check(ground.material == NSVisualEffectMaterialWindowBackground, @"in full screen the band takes the window's color, as over the source");
        check(fabs(NSHeight(ground.frame) - band) < 0.5, @"in full screen the band is no higher than the band of the toolbar");
        check(!ground.hidden && [ground hitTest:[ground.superview convertPoint:NSMakePoint(NSMidX(ground.frame), NSMidY(ground.frame)) fromView:ground.superview]] == nil,
              @"clicks pass through the band");
        // A new subview of the scroll view, as AppKit adds a scroller, does not leave the band under it.
        scroll.hasHorizontalScroller = YES;
        [scroll tile];
        TSPreviewViewDidLayout(pdf);
        check(scroll.subviews.lastObject == Ground(scroll), @"the band stays over the views of the scroll view after AppKit adds one");

        ((TSFullSplitWindow *)window).inFullScreen = NO;
        TSPreviewViewDidLayout(pdf);
        Pump();
        ground = Ground(scroll);
        clipAt = [scroll.subviews indexOfObjectIdenticalTo:scroll.contentView];
        check(ground && clipAt + 1 < scroll.subviews.count && scroll.subviews[clipAt + 1] == ground &&
              ground.material == NSVisualEffectMaterialTitlebar, @"leaving full screen puts the band back under AppKit's blur");
        printf("PASS: %d band checks over the Preview of the single window\n", checks);
    }
    return 0;
}
'''
with tempfile.TemporaryDirectory(prefix='texshop-band-ground-') as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    (temp / 'TSPreviewScrollerKeeper.m').write_text(keeper, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I', str(root / 'Tests'), *include_args(root),
                    '-framework', 'Cocoa', '-framework', 'Quartz', str(temp / 'test.m'),
                    str(temp / 'TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    home = temp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(temp / 'test')], capture_output=True, text=True, timeout=60,
                            env=dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home)))
    if args.mutation:
        assert result.returncode == 1 and 'FAIL:' in result.stderr, result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    elif result.returncode:
        raise SystemExit(result.stdout + result.stderr)
    else:
        print(result.stdout, end='')
