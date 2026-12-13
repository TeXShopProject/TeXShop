#!/usr/bin/env python3
"""Draws the picture of the LaTeX Panel in the manual (Graphics/latexpanel.png) from the panel as TeXShop makes it:
the English nib loaded offscreen with its controller, the catalog and the factory defaults of the source tree, in the
light appearance at twice its size. No window is shown.

  make-manual-latexpanel-figure.py [output.png]   (default: DocumentSources/Manual Source/Graphics/latexpanel.png)"""
from pathlib import Path
import subprocess, sys, tempfile
from source_tree import include_args
from panel_sources import DEFINE, panel_controller_sources, panel_environment
root = Path(__file__).resolve().parents[1]
output = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else root / 'DocumentSources/Manual Source/Graphics/latexpanel.png'

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "PanelEnvironment.h"
#import "TSLaTeXPanelController.h"

// The window with its title bar, drawn into a bitmap of twice its size in points.
static BOOL Draw(NSWindow *window, NSString *path) {
    NSView *frame = window.contentView.superview ?: window.contentView;
    [frame layoutSubtreeIfNeeded];
    NSRect bounds = frame.bounds;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(2 * NSWidth(bounds)) pixelsHigh:(NSInteger)(2 * NSHeight(bounds))
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = bounds.size;
    [frame.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSColor.windowBackgroundColor setFill];
        NSRectFill(bounds);
        [NSGraphicsContext restoreGraphicsState];
    }];
    [frame cacheDisplayInRect:bounds toBitmapImageRep:rep];
    NSMutableDictionary *properties = [NSMutableDictionary dictionary];
    return [[rep representationUsingType:NSBitmapImageFileTypePNG properties:properties] writeToFile:path atomically:YES];
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    TSInstallPanelEnvironment();
    TSLaTeXPanelController *panel = [[TSLaTeXPanelController alloc] initWithWindow:nil];
    NSArray *objects = nil;
    if (![[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:@(argv[1])] bundle:nil] instantiateWithOwner:panel topLevelObjects:&objects]) return 1;
    [panel windowDidLoad];
    NSWindow *window = panel.window;
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [window layoutIfNeeded]; [window displayIfNeeded];
    if (!Draw(window, @(argv[2]))) return 1;
    printf("DRAWN %s %.0f x %.0f points\n", argv[2], NSWidth(window.frame), NSHeight(window.frame));
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-figure-') as tmp:
    tmp = Path(tmp)
    (tmp / 'figure.m').write_text(PROGRAM, encoding='utf-8')
    binary = tmp / 'figure'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', DEFINE, '-I', str(root / 'Tests'), *include_args(root),
                    str(tmp / 'figure.m'), *panel_controller_sources(root), '-o', str(binary)], check=True)
    nib = root / 'Resources/Interfaces/Base.lproj/completionpanel1.2.nib'
    nib = nib / 'keyedobjects-101300.nib' if (nib / 'keyedobjects-101300.nib').exists() else nib / 'keyedobjects.nib'
    private = tmp / 'tmp'; private.mkdir()
    env = dict(panel_environment(root, tmp / 'home'), HOME=str(tmp / 'home'), TMPDIR=str(private) + '/')
    result = subprocess.run([str(binary), str(nib), str(output)], capture_output=True, text=True, timeout=120, env=env)
    print(result.stdout, end=''); print(result.stderr[-3000:], end='', file=sys.stderr)
    sys.exit(result.returncode)
