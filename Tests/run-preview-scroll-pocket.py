#!/usr/bin/env python3
"""AppKit's blur under the band over the Preview of the single window (macOS 26 and later, #74).

In full screen AppKit gives the Preview's blur under the band (a view of the class
NSScrollPocket) the height of the toolbar's own window, so it hangs 16 points below the
band, while the source's blur ends with the band. TeXShop hides a blur longer than the
band in the single window and paints the band in the window's color instead, so the
Preview and the source end at the same height. No public interface sets the height of
that blur; finding it by the name of its class is kept on purpose
(Documentation/macOS-resources.md).

The test checks that AppKit still puts a view of that class into the scroll view of a
PDF view under a toolbar, so that a rename in a new macOS shows here, and that the
keeper hides a blur longer than the band only in the single window and shows it again
when it fits. The windows are never ordered on screen.
"""
import argparse, os, subprocess, tempfile
from pathlib import Path
from source_tree import include_args

MUTATIONS = {
    # The blur longer than the band is left as it is.
    'pocket-kept': ('                pocket.hidden = YES;\n', ''),
    # A blur hidden once stays hidden after it fits again.
    'pocket-not-shown-again': ('            pocket.hidden = NO;\n', ''),
    # The blur is looked for under another name.
    'pocket-name': ('isEqualToString:@"NSScrollPocket"', 'isEqualToString:@"NSScrollPocketView"'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
keeper = (root / 'Sources/Preview/TSPreviewScrollerKeeper.m').read_text(encoding='utf-8')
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
@end
@implementation TSFullSplitWindow
@end
static PDFDocument *Document(void) {
    PDFDocument *document = [PDFDocument new];
    for (int i = 0; i < 3; i++) [document insertPage:[[PDFPage alloc] init] atIndex:i];
    return document;
}
static void Pump(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
static NSArray<NSView *> *Pockets(NSScrollView *scroll) {
    NSMutableArray *pockets = [NSMutableArray array];
    for (NSView *subview in scroll.subviews)
        if ([NSStringFromClass(subview.class) isEqualToString:@"NSScrollPocket"]) [pockets addObject:subview];
    return pockets;
}
static NSVisualEffectView *Ground(NSScrollView *scroll) {
    for (NSView *subview in scroll.subviews)
        if ([subview isKindOfClass:NSVisualEffectView.class] && [subview.className hasPrefix:@"TS"] && !subview.hidden)
            return (NSVisualEffectView *)subview;
    return nil;
}
static PDFView *Preview(Class windowClass, NSWindow **out) {
    NSWindow *window = [[windowClass alloc] initWithContentRect:NSMakeRect(0, 0, 700, 520)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    window.toolbarStyle = NSWindowToolbarStyleUnified;
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSPreviewScrollPocketTest"];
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
// AppKit's height for the blur in full screen: longer than the band.
static void Stretch(NSArray<NSView *> *pockets, CGFloat height) {
    for (NSView *pocket in pockets) {
        NSRect frame = pocket.frame;
        frame.size.height = height;
        pocket.frame = frame;
    }
}
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        if (@available(macOS 26.0, *)) {} else { printf("SKIP: the blur under the band comes with macOS 26\n"); return 0; }

        NSWindow *window = nil;
        PDFView *pdf = Preview(TSFullSplitWindow.class, &window);
        NSScrollView *scroll = pdf.documentView.enclosingScrollView;
        CGFloat band = window.contentView.safeAreaInsets.top;
        check(band > 20, @"the window runs its content under a band");
        NSArray<NSView *> *pockets = Pockets(scroll);
        check(pockets.count > 0, @"AppKit puts its blur under the band (NSScrollPocket) into the scroll view of the Preview");
        for (NSView *pocket in pockets) check(!pocket.hidden, @"a blur that fits the band is shown");
        check(Ground(scroll).material == NSVisualEffectMaterialTitlebar, @"with AppKit's blur shown the band of TeXShop is a blur");

        Stretch(pockets, band + 16);
        TSPreviewViewDidLayout(pdf);
        for (NSView *pocket in pockets) check(pocket.hidden, @"a blur longer than the band is hidden in the single window");
        check(Ground(scroll).material == NSVisualEffectMaterialWindowBackground,
              @"with AppKit's blur hidden the band takes the window's color, as over the source");
        check(fabs(NSHeight(Ground(scroll).frame) - band) < 0.5, @"the band is as high as the band of the toolbar");

        Stretch(pockets, band);
        TSPreviewViewDidLayout(pdf);
        for (NSView *pocket in pockets) check(!pocket.hidden, @"the blur is shown again once it fits the band");
        check(Ground(scroll).material == NSVisualEffectMaterialTitlebar, @"the band is a blur again once AppKit's blur fits");

        NSWindow *plainWindow = nil;
        PDFView *plain = Preview(NSWindow.class, &plainWindow);
        NSScrollView *plainScroll = plain.documentView.enclosingScrollView;
        NSArray<NSView *> *plainPockets = Pockets(plainScroll);
        Stretch(plainPockets, band + 16);
        TSPreviewViewDidLayout(plain);
        for (NSView *pocket in plainPockets) check(!pocket.hidden, @"a Preview of a window of its own keeps AppKit's blur");
        printf("PASS: %d checks of AppKit's blur under the band of the Preview\n", checks);
    }
    return 0;
}
'''
with tempfile.TemporaryDirectory(prefix='texshop-scroll-pocket-') as temp:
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
