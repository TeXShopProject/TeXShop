#!/usr/bin/env python3
"""Check that adding the toolbar no longer makes the windows of a document taller each time (#71).

On macOS 26 and later the source window, the Preview and the single window show their content under the
toolbar, and the frame saved under their name has the toolbar's height in it. They take that frame
before setupToolbar gives them their toolbar; adding the toolbar made them taller by its height, and the
taller frame was saved again: each document opened made the Preview taller, and the hidden windows grew
on each launch. These windows now keep the saved frame. A window whose content starts below the toolbar
(the old Preview, the HTML window, every window before macOS 26), whose saved frame does not have the
toolbar in it, and a window without a saved frame (the size of the nib) grow with their toolbar as before.

The production functions run unchanged on real windows with real toolbars and the real
TSDocumentWindowPrepare, never shown (ordering is disabled), with AppKit saving their frames in the
defaults of a private home. --mutation NAME leaves out one part (see MUTATIONS); the harness must fail.
"""
import argparse
import os
import re
import subprocess
import tempfile
from pathlib import Path
from production_fragments import verify_embedded

START = '// On macOS 26 and later the source window, the Preview and the single window show their content under\n'
END = '        [window setFrame: frame display: NO];\n}\n'
SETUP_START = '- (void) setupToolbar\n'
KEPT = {'source': r'TSSetToolbarKeepingFrame\(\(NSWindow \*\)\[self textWindow\], \[self makeToolbar: kSourceToolbarIdentifier\],\s*'
                  r'TSWindowTookFrameWithToolbar\(\(NSWindow \*\)\[self textWindow\], \[SUD integerForKey: DocumentWindowPosModeKey\] == DocumentWindowPosSave\)\);',
        'Preview': r'TSSetToolbarKeepingFrame\(self\.pdfKitWindow, \[self makeToolbar: kPDFKitToolbarIdentifier\],\s*'
                   r'TSWindowTookFrameWithToolbar\(self\.pdfKitWindow, \[SUD integerForKey: PdfWindowPosModeKey\] == PdfWindowPosSave\)\);',
        'single window': r'TSSetToolbarKeepingFrame\(\(NSWindow \*\)\[self fullSplitWindow\], \[self makeToolbar: kFullWindowToolbarIdentifier\],\s*'
                         r'TSWindowTookFrameWithToolbar\(\(NSWindow \*\)\[self fullSplitWindow\], YES\)\);'}
PLAIN = {'old Preview': '[[self pdfWindow] setToolbar: [self makeToolbar: kPDFToolbarIdentifier]];',
         'HTML window': '[[self htmlWindow] setToolbar: [self makeToolbar: kHtmlWindowToolbarIdentifier]];'}
MUTATIONS = {
    'frame-not-kept': ('keep', '    if (keepFrame && ! NSEqualRects(window.frame, frame))\n        [window setFrame: frame display: NO];\n', ''),
    # The fourth audit: a window without a saved frame kept the nib's frame and lost the toolbar's height.
    'nib-frame-kept': ('keep', '\n        && [SUD objectForKey: [@"NSWindow Frame " stringByAppendingString: name]] != nil', ''),
    # The fourth audit: a window whose content starts below the toolbar became lower each time.
    'content-below-toolbar-kept': ('keep', 'TSDocumentWindowsUseFullSizeContent() && ', ''),
    'preview-toolbar-direct': ('setup', 'TSSetToolbarKeepingFrame(self.pdfKitWindow, [self makeToolbar: kPDFKitToolbarIdentifier],',
                               '[self.pdfKitWindow setToolbar: [self makeToolbar: kPDFKitToolbarIdentifier]]; (void)('),
    'html-window-kept': ('setup', PLAIN['HTML window'], 'TSSetToolbarKeepingFrame((NSWindow *)[self htmlWindow], [self makeToolbar: kHtmlWindowToolbarIdentifier], YES);'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Windows/TSToolbarController.m').read_text(encoding='latin1')
assert source.count(START) == 1 and source.count(SETUP_START) == 1
start = source.index(START)
keep = source[start:source.index(END, start) + len(END)]
setup_start = source.index(SETUP_START)
setup = source[setup_start:source.index('\n}\n', setup_start) + 3]
fragments = [('statements: TSWindowTookFrameWithToolbar and TSSetToolbarKeepingFrame', source, keep)]
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    text = keep if which == 'keep' else setup
    assert text.count(old) == 1, args.mutation
    text = text.replace(old, new)
    if which == 'keep': keep = text
    else: setup = text

# setupToolbar: the three windows with content under the toolbar keep their saved frame, the two others
# take their toolbar as before (read from the production method).
setup_ok = all(re.search(p, setup) for p in KEPT.values()) and all(setup.count(p) == 1 for p in PLAIN.values()) \
    and setup.count('setToolbar:') == len(PLAIN)

program = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TSDocumentWindowGlass.h"
#define SUD [NSUserDefaults standardUserDefaults]
static int failures;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }
// Whether the windows show their content under the toolbar: macOS 26 and later, or earlier.
static BOOL testFullSize = YES;
static BOOL TestUsesFullSizeContent(void) { return testFullSize; }
#define TSDocumentWindowsUseFullSizeContent() TestUsesFullSizeContent()
KEEPFUNCTIONS
#undef TSDocumentWindowsUseFullSizeContent
static void TSNeverOrder(id receiver, SEL selector, NSWindowOrderingMode mode, NSInteger relative) {}

@interface Delegate : NSObject <NSToolbarDelegate>
@end
@implementation Delegate
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)t { return @[@"one"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)t { return @[@"one"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)t itemForItemIdentifier:(NSString *)i willBeInsertedIntoToolbar:(BOOL)f {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:i]; item.label = @"One"; return item;
}
@end

static void pump(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]]; }
static NSString *saved(NSString *name) { return [SUD stringForKey:[@"NSWindow Frame " stringByAppendingString:name]]; }
// The height in the saved frame (AppKit writes the place for the screen it is on).
static double savedHeight(NSString *name) { NSArray *parts = [saved(name) componentsSeparatedByString:@" "]; return parts.count > 3 ? [parts[3] doubleValue] : -1; }
// A window of a document as it opens: the frame saved under its name (as the nib takes it), the toolbar
// as setupToolbar gives it (kept by the production rule, or added directly as before), then the chrome.
static NSWindow *opened(NSString *name, Delegate *delegate, BOOL direct) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 90, 600, 400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    w.toolbarStyle = NSWindowToolbarStyleExpanded;
    [w setFrameUsingName:name];
    [w setFrameAutosaveName:name];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:[@"Test-" stringByAppendingString:name]];
    toolbar.delegate = delegate;
    if (direct) [w setToolbar:toolbar];
    else TSSetToolbarKeepingFrame(w, toolbar, TSWindowTookFrameWithToolbar(w, YES));
    if (testFullSize) TSDocumentWindowPrepare(w);
    pump();
    return w;
}
static NSArray *threeTimes(NSString *name, Delegate *delegate, BOOL direct) {
    NSMutableArray *heights = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSWindow *w = opened(name, delegate, direct);
        check(w.toolbar != nil && !w.isVisible, @"fixture: the window has its toolbar and is not shown");
        [heights addObject:@(NSHeight(w.frame))];
        [w setFrameAutosaveName:@""];
        [w close];
    }
    return heights;
}
static NSString *list(NSArray *a) { return [a componentsJoinedByString:@", "]; }

int main(void) { @autoreleasepool {
    method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(orderWindow:relativeTo:)), (IMP)TSNeverOrder);
    [NSApplication sharedApplication];
    Delegate *delegate = [Delegate new];
    NSString *frame700 = @"80 90 600 700 0 0 1440 900 ";

    // macOS 26 and later: the saved frame has the toolbar's height in it.
    testFullSize = YES;
    [SUD setObject:frame700 forKey:@"NSWindow Frame Direct"];
    NSArray *direct = threeTimes(@"Direct", delegate, YES);
    check([direct[1] doubleValue] > [direct[0] doubleValue] && [direct[2] doubleValue] > [direct[1] doubleValue],
          [NSString stringWithFormat:@"fixture: with the toolbar added directly, the window is taller each time (%@)", list(direct)]);
    [SUD setObject:frame700 forKey:@"NSWindow Frame Saved"];
    NSArray *kept = threeTimes(@"Saved", delegate, NO);
    check([kept isEqual:@[@700, @700, @700]], [NSString stringWithFormat:@"a window saved at 700 opens at 700 each time (%@)", list(kept)]);
    check(savedHeight(@"Saved") == 700, [NSString stringWithFormat:@"and the height saved for it stays 700 (%@)", saved(@"Saved")]);

    // Without a saved frame the window has the nib's size and grows with its toolbar, once.
    [SUD removeObjectForKey:@"NSWindow Frame First"];
    NSWindow *bare = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 90, 600, 400) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    CGFloat nib = NSHeight(bare.frame);
    NSArray *first = threeTimes(@"First", delegate, NO);
    check([first[0] doubleValue] > nib && [first[1] isEqual:first[0]] && [first[2] isEqual:first[0]],
          [NSString stringWithFormat:@"without a saved frame the window grows with its toolbar the first time only (nib %.0f: %@)", nib, list(first)]);

    // Before macOS 26, and for the old Preview and the HTML window: the content starts below the toolbar,
    // and the frame saved for the window is without the toolbar.
    testFullSize = NO;
    [SUD setObject:frame700 forKey:@"NSWindow Frame Below"];
    NSArray *below = threeTimes(@"Below", delegate, NO);
    check([below[0] doubleValue] > 700 && [below[1] isEqual:below[0]] && [below[2] isEqual:below[0]] && savedHeight(@"Below") == 700,
          [NSString stringWithFormat:@"content below the toolbar: the window grows with its toolbar as before and does not become lower (%@, saved %@)", list(below), saved(@"Below")]);

    {   CGFloat h = 0; TSSetToolbarKeepingFrame(nil, nil, YES); check(h == 0, @"no window: nothing happens"); }
    check(SETUPOK, @"setupToolbar keeps the saved frame of the source window, the Preview and the single window, and gives the old Preview and the HTML window their toolbars as before");
    if (failures) return 1;
    puts("PASS: the windows of a document keep their height as their toolbars are added");
} return 0; }
'''
program = program.replace('KEEPFUNCTIONS', keep).replace('SETUPOK', 'YES' if setup_ok else 'NO')
verify_embedded(program, fragments if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-toolbar-keeps-frame-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text(program, encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'), '-I', str(root / 'Sources/Windows'),
                    str(temp / 'test.m'), str(root / 'Sources/Windows/TSDocumentWindowGlass.m'), '-o', str(temp / 'test')], check=True)
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(temp / 'test')], timeout=90, env=environment, capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if args.mutation:
        assert result.returncode != 0, 'mutation not detected: ' + args.mutation
        print('PASS: detected mutation ' + args.mutation + ': ' + [l for l in output.splitlines() if l.startswith('FAIL')][0])
    else:
        print(output)
        result.check_returncode()
