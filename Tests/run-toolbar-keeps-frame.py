#!/usr/bin/env python3
"""Check that adding the toolbar no longer makes the windows of a document taller each time (#71).

On macOS 26 and later the source window, the Preview and the single window show their content under the
toolbar, and a frame saved from them has the toolbar's height in it; a frame saved before macOS 26, or
from a window whose content starts below the toolbar, does not. The windows take their saved frame (or
the fixed position of Settings) before setupToolbar gives them their toolbar; adding the toolbar made
them taller by its height, and the taller frame was saved again: each document opened made the Preview
taller, the hidden windows grew on each launch, and each "use the current position" of Settings made the
fixed position taller. TeXShop now notes which saved frames were saved with the toolbar in them, and a
window keeps only such a frame; any other frame, and the size of the nib, grow with the toolbar once, as
before, and are then saved with it. A frame saved before macOS 26 thus shows the window as high as it was;
one saved on macOS 26 by a TeXShop that did not note it (a 6.00 beta) cannot be told from it and grows once.

The production code runs unchanged on real windows with real toolbars, never shown (ordering is disabled),
with AppKit saving their frames in the defaults of a private home: TSWindowTookFrameWithToolbar and
TSSetToolbarKeepingFrame, the statements of setupToolbar that save the windows and note their frames
after TSDocumentWindowPrepare, TSSavedFrame.h (TSNoteSavedFrame, TSWindowTakeSavedFrame) and
TSDocumentWindowGlass.m (TSDocumentWindowPrepare). The calls in setupToolbar, setupFromPreferences and the places that save a fixed
position are read from the sources. --mutation NAME leaves out one part (see MUTATIONS); the harness must fail.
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
LOOP_START = '    // From now on AppKit saves these windows as they are made: with their content under the toolbar on\n'
LOOP_END = '        TSNoteSavedFrame([@"NSWindow Frame " stringByAppendingString: window.frameAutosaveName], window);\n    }\n'
SETUP_START = '- (void) setupToolbar\n'
KEPT = [r'TSSetToolbarKeepingFrame\(\(NSWindow \*\)\[self textWindow\], \[self makeToolbar: kSourceToolbarIdentifier\],\s*TSWindowTookFrameWithToolbar\(\(NSWindow \*\)\[self textWindow\]\)\);',
        r'TSSetToolbarKeepingFrame\(self\.pdfKitWindow, \[self makeToolbar: kPDFKitToolbarIdentifier\],\s*TSWindowTookFrameWithToolbar\(self\.pdfKitWindow\)\);',
        r'TSSetToolbarKeepingFrame\(\(NSWindow \*\)\[self fullSplitWindow\], \[self makeToolbar: kFullWindowToolbarIdentifier\],\s*TSWindowTookFrameWithToolbar\(\(NSWindow \*\)\[self fullSplitWindow\]\)\);',
        r'TSSetToolbarKeepingFrame\(\(NSWindow \*\)\[self pdfWindow\], \[self makeToolbar: kPDFToolbarIdentifier\],\s*TSWindowTookFrameWithToolbar\(\(NSWindow \*\)\[self pdfWindow\]\)\);']
PLAIN = ['[[self htmlWindow] setToolbar: [self makeToolbar: kHtmlWindowToolbarIdentifier]];']
TAKEN = ['TSWindowTakeSavedFrame(textWindow, DocumentWindowFixedPosKey);', 'TSWindowTakeSavedFrame(textWindow, PortableDocumentWindowFixedPosKey);',
         'TSWindowTakeSavedFrame(self.pdfKitWindow, PdfWindowFixedPosKey);', 'TSWindowTakeSavedFrame(self.pdfKitWindow, PortablePdfWindowFixedPosKey);',
         'TSWindowTakeSavedFrame(pdfWindow, PdfWindowFixedPosKey);', 'TSWindowTakeSavedFrame(pdfWindow, PortablePdfWindowFixedPosKey);']
MUTATIONS = {
    'frame-not-kept': ('keep', '    if (keepFrame && ! NSEqualRects(window.frame, frame))\n        [window setFrame: frame display: NO];\n', ''),
    # The fifth audit: a frame saved before macOS 26 was kept and the window became lower.
    'unmarked-frame-kept': ('keep', ' && TSSavedFrameHasToolbar(key)', ''),
    'marks-not-renewed': ('loop', '        TSNoteSavedFrame([@"NSWindow Frame " stringByAppendingString: window.frameAutosaveName], window);\n', ''),
    'preview-toolbar-direct': ('setup', 'TSSetToolbarKeepingFrame(self.pdfKitWindow, [self makeToolbar: kPDFKitToolbarIdentifier],',
                               '[self.pdfKitWindow setToolbar: [self makeToolbar: kPDFKitToolbarIdentifier]]; (void)('),
    'html-window-kept': ('setup', PLAIN[0], 'TSSetToolbarKeepingFrame((NSWindow *)[self htmlWindow], [self makeToolbar: kHtmlWindowToolbarIdentifier], YES);'),
    # The fifth audit: a fixed position saved on macOS 26 became taller each time it was saved again.
    'fixed-position-not-noted': ('preferences', '		TSNoteSavedFrame(PdfWindowFixedPosKey, activeWindow);\n', ''),
    'fixed-position-not-remembered': ('document', TAKEN[2], '[self.pdfKitWindow setFrameFromString:[SUD stringForKey:PdfWindowFixedPosKey]];'),
    # The seventh audit: the old Preview took the fixed position of the Preview and grew with its toolbar.
    'old-preview-toolbar-direct': ('setup', 'TSSetToolbarKeepingFrame((NSWindow *)[self pdfWindow], [self makeToolbar: kPDFToolbarIdentifier],',
                                   '[[self pdfWindow] setToolbar: [self makeToolbar: kPDFToolbarIdentifier]]; (void)('),
    # The eighth audit: the rule asked for macOS 26 again, and a frame saved with the toolbar in it grew
    # before macOS 26.
    'system-asked-again': ('keep', '    return key != nil && ', '    return TSDocumentWindowsUseFullSizeContent() && key != nil && '),
    'old-preview-fixed-position-not-remembered': ('document', TAKEN[4], '[pdfWindow setFrameFromString:[SUD stringForKey:PdfWindowFixedPosKey]];'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
toolbar = (root / 'Sources/Windows/TSToolbarController.m').read_text(encoding='latin1')
document = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin1')
preferences = (root / 'Sources/Settings/TSPreferences.m').read_text(encoding='latin1')

def span(source, start_marker, end_marker):
    assert source.count(start_marker) == 1, start_marker
    start = source.index(start_marker)
    return source[start:source.index(end_marker, start) + len(end_marker)]

parts = {'keep': span(toolbar, START, END), 'loop': span(toolbar, LOOP_START, LOOP_END),
         'setup': span(toolbar, SETUP_START, '\n}\n'), 'document': document, 'preferences': preferences}
fragments = [('statements: TSWindowTookFrameWithToolbar and TSSetToolbarKeepingFrame', toolbar, parts['keep']),
             ('statements: setupToolbar saves the windows and notes their frames', toolbar, parts['loop'])]
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert parts[which].count(old) == 1, args.mutation
    parts[which] = parts[which].replace(old, new)

# The calls read from the sources: the three windows through the rule, the two others as before; the fixed
# positions taken through TSWindowTakeSavedFrame; every fixed position saved from a live window noted.
setup = parts['setup']
setup_ok = all(re.search(p, setup) for p in KEPT) and all(setup.count(p) == 1 for p in PLAIN) \
    and setup.count('setToolbar:') == len(PLAIN) and parts['loop'] in setup
def uncommented(text):
    return re.sub(r'/\*.*?\*/', '', text, flags=re.S)
FIXED = ('DocumentWindowFixedPosKey', 'PortableDocumentWindowFixedPosKey', 'PdfWindowFixedPosKey', 'PortablePdfWindowFixedPosKey')
taken_ok = all(parts['document'].count(t) == 1 for t in TAKEN) \
    and not re.search(r'\[(textWindow|self\.pdfKitWindow|pdfWindow) setFrameFromString:\[SUD stringForKey:\w*FixedPosKey\]\]', uncommented(parts['document']))
noted_ok = True
saves = 0
for text in (parts['document'], parts['preferences']):
    for match in re.finditer(r'\[SUD setObject:\[activeWindow stringWithSavedFrame\] forKey:(\w+)\];(\n\s*TSNoteSavedFrame\((\w+), activeWindow\);)?', uncommented(text)):
        if match.group(1) in FIXED:
            saves += 1
            if match.group(3) != match.group(1):
                noted_ok = False
noted_ok = noted_ok and saves == 6

program = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TSDocumentWindowGlass.h"
#import "TSSavedFrame.h"
#define SUD [NSUserDefaults standardUserDefaults]
static int failures;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }
// Whether the window shows its content under the toolbar: the source window, the Preview and the single
// window on macOS 26 and later; not the old Preview, nor any window before macOS 26.
static BOOL testFullSize = YES;
// Whatever the rule asks of the system follows the same switch: macOS 26 and later, or earlier.
static BOOL TestUsesFullSizeContent(void) { return testFullSize; }
#define TSDocumentWindowsUseFullSizeContent() TestUsesFullSizeContent()
KEEPFUNCTIONS
#undef TSDocumentWindowsUseFullSizeContent
static void TSNeverOrder(id receiver, SEL selector, NSWindowOrderingMode mode, NSInteger relative) {}

// The end of setupToolbar, for one window of a document.
@interface Document : NSObject
@property NSWindow *textWindow, *pdfKitWindow, *fullSplitWindow;
- (void)saveWindows;
@end
@implementation Document
- (void)saveWindows
{
LOOPSTATEMENTS}
@end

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
static double heightOf(NSString *frame) { NSArray *p = [frame componentsSeparatedByString:@" "]; return p.count > 3 ? [p[3] doubleValue] : -1; }
static NSString *autosaveKey(NSString *name) { return [@"NSWindow Frame " stringByAppendingString:name]; }
static Delegate *delegate;

// A window of a document as it opens: the frame saved under its name (as the nib takes it), or the fixed
// position (as setupFromPreferences takes it), the toolbar as setupToolbar gives it (or added directly, as
// before), the chrome, and the end of setupToolbar.
static NSWindow *opened(NSString *name, NSString *fixedKey, BOOL direct) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 90, 600, 400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    w.toolbarStyle = NSWindowToolbarStyleExpanded;
    [w setFrameUsingName:name];
    [w setFrameAutosaveName:name];
    if (fixedKey) TSWindowTakeSavedFrame(w, fixedKey);
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:[@"Test-" stringByAppendingString:name]];
    toolbar.delegate = delegate;
    if (direct) [w setToolbar:toolbar];
    else TSSetToolbarKeepingFrame(w, toolbar, TSWindowTookFrameWithToolbar(w));
    if (testFullSize) TSDocumentWindowPrepare(w);
    Document *d = [Document new]; d.pdfKitWindow = w;
    if (!direct) [d saveWindows];
    pump();
    return w;
}
// Opened three times; resave: the fixed position saved again from the window each time, as "use the
// current position" of Settings does.
static NSMutableArray *lastFrames;
static NSArray *threeTimes(NSString *name, NSString *fixedKey, BOOL direct, BOOL resave) {
    NSMutableArray *heights = [NSMutableArray array];
    lastFrames = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSWindow *w = opened(name, fixedKey, direct);
        check(w.toolbar != nil && !w.isVisible, @"fixture: the window has its toolbar and is not shown");
        [heights addObject:@(NSHeight(w.frame))];
        [lastFrames addObject:NSStringFromRect(w.frame)];
        if (resave) { [SUD setObject:[w stringWithSavedFrame] forKey:fixedKey]; TSNoteSavedFrame(fixedKey, w); }
        [w setFrameAutosaveName:@""];
        [w close];
    }
    return heights;
}
static NSString *list(NSArray *a) { return [a componentsJoinedByString:@", "]; }
// The frame a window shown `height` high saves, with its content under the toolbar or below it.
static NSString *shownAndSaved(CGFloat height, BOOL underToolbar) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 90, 600, 400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    w.toolbarStyle = NSWindowToolbarStyleExpanded;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"Test-Shown"];
    toolbar.delegate = delegate;
    [w setToolbar:toolbar];
    if (underToolbar) TSDocumentWindowPrepare(w);
    [w setFrame:NSMakeRect(80, 400, 600, height) display:NO];
    NSString *frame = [w stringWithSavedFrame];
    [w close];
    return frame;
}
static void mark(NSString *key, BOOL withToolbar) {
    NSMutableArray *keys = [[SUD arrayForKey:@"TSSavedFramesWithToolbar"] ?: @[] mutableCopy];
    [keys removeObject:key]; if (withToolbar) [keys addObject:key];
    [SUD setObject:keys forKey:@"TSSavedFramesWithToolbar"];
}

int main(void) { @autoreleasepool {
    method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(orderWindow:relativeTo:)), (IMP)TSNeverOrder);
    [NSApplication sharedApplication];
    delegate = [Delegate new];
    NSString *frame700 = @"80 90 600 700 0 0 1440 900 ";

    // macOS 26 and later.
    testFullSize = YES;
    [SUD setObject:frame700 forKey:autosaveKey(@"Direct")];
    NSArray *direct = threeTimes(@"Direct", nil, YES, NO);
    check([direct[1] doubleValue] > [direct[0] doubleValue] && [direct[2] doubleValue] > [direct[1] doubleValue],
          [NSString stringWithFormat:@"fixture: with the toolbar added directly, the window is taller each time (%@)", list(direct)]);
    [SUD setObject:frame700 forKey:autosaveKey(@"Saved")]; mark(autosaveKey(@"Saved"), YES);
    NSArray *kept = threeTimes(@"Saved", nil, NO, NO);
    check([kept isEqual:@[@700, @700, @700]] && heightOf([SUD stringForKey:autosaveKey(@"Saved")]) == 700,
          [NSString stringWithFormat:@"a frame saved with the toolbar in it: 700 each time, and 700 stays saved (%@; %@)", list(kept), [SUD stringForKey:autosaveKey(@"Saved")]]);
    // A frame saved before macOS 26 (TeXShop 5 included), from a window shown 700 high whose content starts
    // below the toolbar: the window is shown 700 high again, and keeps that height.
    NSString *earlierFrame = shownAndSaved(700, NO);
    check(heightOf(earlierFrame) < 700, [NSString stringWithFormat:@"fixture: saved with the content below the toolbar, the frame is lower than the window was shown (%@)", earlierFrame]);
    [SUD setObject:earlierFrame forKey:autosaveKey(@"Earlier")]; mark(autosaveKey(@"Earlier"), NO);
    NSArray *earlier = threeTimes(@"Earlier", nil, NO, NO);
    check([earlier isEqual:@[@700, @700, @700]],
          [NSString stringWithFormat:@"a frame saved before macOS 26: the window is shown as high as it was then, each time (%@)", list(earlier)]);
    // A frame saved on macOS 26 by a TeXShop without the notes (a 6.00 beta): it cannot be told from the one
    // above, and grows once, as each opening did with that TeXShop, and then keeps its height.
    NSString *betaFrame = shownAndSaved(700, YES);
    check(heightOf(betaFrame) == 700, [NSString stringWithFormat:@"fixture: saved with the content under the toolbar, the frame is as high as the window was shown (%@)", betaFrame]);
    [SUD setObject:betaFrame forKey:autosaveKey(@"Beta")]; mark(autosaveKey(@"Beta"), NO);
    NSArray *beta = threeTimes(@"Beta", nil, NO, NO);
    check([beta[0] doubleValue] > 700 && [lastFrames[1] isEqual:lastFrames[0]] && [lastFrames[2] isEqual:lastFrames[0]],
          [NSString stringWithFormat:@"a frame saved on macOS 26 without a note: it grows once and then keeps its frame (%@)", list(lastFrames)]);
    NSWindow *bare = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 90, 600, 400) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    CGFloat nib = NSHeight(bare.frame);
    NSArray *first = threeTimes(@"First", nil, NO, NO);
    check([first[0] doubleValue] > nib && [first[1] isEqual:first[0]] && [first[2] isEqual:first[0]],
          [NSString stringWithFormat:@"without a saved frame the window grows with its toolbar the first time only (nib %.0f: %@)", nib, list(first)]);

    // Fixed positions of Settings, saved again from the window each time.
    [SUD setObject:frame700 forKey:@"FixedNew"]; mark(@"FixedNew", YES);
    NSArray *fixedNew = threeTimes(@"FixedNewWindow", @"FixedNew", NO, YES);
    check([fixedNew isEqual:@[@700, @700, @700]], [NSString stringWithFormat:@"a fixed position saved with the toolbar in it, saved again each time: 700 each time (%@)", list(fixedNew)]);
    [SUD setObject:earlierFrame forKey:@"FixedOld"]; mark(@"FixedOld", NO);
    NSArray *fixedOld = threeTimes(@"FixedOldWindow", @"FixedOld", NO, YES);
    check([fixedOld isEqual:@[@700, @700, @700]],
          [NSString stringWithFormat:@"a fixed position saved before macOS 26, saved again each time: as high as the window was then, each time (%@)", list(fixedOld)]);

    // A window whose content starts below the toolbar: the old Preview, and every window before macOS 26.
    testFullSize = NO;
    // A frame saved on macOS 26, opened before macOS 26: the window is shown as high as it was, and its
    // frame is saved again without the toolbar, which it then grows with.
    [SUD setObject:shownAndSaved(700, YES) forKey:autosaveKey(@"Below")]; mark(autosaveKey(@"Below"), YES);
    NSArray *below = threeTimes(@"Below", nil, NO, NO);
    check([below isEqual:@[@700, @700, @700]] && !TSSavedFrameHasToolbar(autosaveKey(@"Below")),
          [NSString stringWithFormat:@"content below the toolbar, a frame saved with the toolbar in it: as high as it was, each time, and saved again without the toolbar (%@)", list(below)]);
    // The fixed position of the Preview, saved from the Preview of macOS 26, taken by the old Preview.
    [SUD setObject:shownAndSaved(700, YES) forKey:@"FixedForOld"]; mark(@"FixedForOld", YES);
    NSArray *forOld = threeTimes(@"OldPreview", @"FixedForOld", NO, NO);
    check([forOld isEqual:@[@700, @700, @700]], [NSString stringWithFormat:@"the old Preview at the fixed position saved from the Preview: as high as that Preview was, each time (%@)", list(forOld)]);
    // A frame saved without the toolbar in it grows with the toolbar as before, and does not become lower.
    [SUD setObject:shownAndSaved(700, NO) forKey:autosaveKey(@"Plain")]; mark(autosaveKey(@"Plain"), NO);
    NSArray *plain = threeTimes(@"Plain", nil, NO, NO);
    check([plain isEqual:@[@700, @700, @700]], [NSString stringWithFormat:@"content below the toolbar, a frame saved without the toolbar in it: as high as it was, each time (%@)", list(plain)]);

    check(SETUPOK, @"setupToolbar keeps the saved frame of the source window, the Preview, the single window and the old Preview by the rule, notes how the first three are saved, and gives the HTML window its toolbar as before");
    check(TAKENOK, @"setupFromPreferences takes the fixed positions of the source window, the Preview and the old Preview through TSWindowTakeSavedFrame");
    check(NOTEDOK, @"every fixed position saved from a window notes how it was saved");
    if (failures) return 1;
    puts("PASS: the windows of a document keep their height as their toolbars are added");
} return 0; }
'''
program = program.replace('KEEPFUNCTIONS', parts['keep']).replace('LOOPSTATEMENTS', parts['loop']) \
    .replace('SETUPOK', 'YES' if setup_ok else 'NO').replace('TAKENOK', 'YES' if taken_ok else 'NO').replace('NOTEDOK', 'YES' if noted_ok else 'NO')
verify_embedded(program, fragments if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-toolbar-keeps-frame-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text(program, encoding='latin1')
    # The defaults of a program without a bundle are named after it: a name of its own for each run.
    binary = temp / ('toolbar-keeps-frame-' + temp.name.rsplit('-', 1)[-1])
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-I', str(root / 'Tests'), '-I', str(root / 'Sources/Windows'),
                    str(temp / 'test.m'), str(root / 'Sources/Windows/TSDocumentWindowGlass.m'), '-o', str(binary)], check=True)
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(binary)], timeout=120, env=environment, capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if args.mutation:
        assert result.returncode != 0, 'mutation not detected: ' + args.mutation
        print('PASS: detected mutation ' + args.mutation + ': ' + [l for l in output.splitlines() if l.startswith('FAIL')][0])
    else:
        print(output)
        result.check_returncode()
