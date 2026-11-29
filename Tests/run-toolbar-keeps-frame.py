#!/usr/bin/env python3
"""Check that adding the toolbar no longer makes the windows of a document taller (#71).

A window of a document takes its frame from its saved place (or the place fixed in Settings) before
setupToolbar gives it its toolbar; that frame was saved with the toolbar. Adding the toolbar made the
window taller by the toolbar's height, and the taller frame was saved again: every document opened made
the Preview taller, and the hidden windows grew on each launch. setupToolbar now adds each toolbar
through TSSetToolbarKeepingFrame, which keeps the frame.

The production function runs unchanged on real windows with real toolbars, never shown, in a private
home. --mutation NAME leaves out one part (see MUTATIONS); the harness must then fail.
"""
import argparse
import os
import re
import subprocess
import tempfile
from pathlib import Path
from production_fragments import method, verify_embedded

KEEP = 'static void TSSetToolbarKeepingFrame(NSWindow *window, NSToolbar *toolbar)'
SETUP = '- (void) setupToolbar'
WINDOWS = ['[self textWindow]', '[self pdfWindow]', 'self.pdfKitWindow', '[self fullSplitWindow]', '[self htmlWindow]']
MUTATIONS = {
    'frame-not-kept': ('keep', '        [window setFrame: frame display: NO];\n', '        ;\n'),
    'preview-toolbar-direct': ('setup', 'TSSetToolbarKeepingFrame(self.pdfKitWindow, [self makeToolbar: kPDFKitToolbarIdentifier]);',
                               '[self.pdfKitWindow setToolbar: [self makeToolbar: kPDFKitToolbarIdentifier]];'),
    'single-window-toolbar-direct': ('setup', 'TSSetToolbarKeepingFrame((NSWindow *)[self fullSplitWindow], [self makeToolbar: kFullWindowToolbarIdentifier]);',
                                     '[[self fullSplitWindow] setToolbar: [self makeToolbar: kFullWindowToolbarIdentifier]];'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Windows/TSToolbarController.m').read_text(encoding='latin1')
parts = {'keep': method(source, KEEP), 'setup': method(source, SETUP)}
fragments = [('complete method: ' + KEEP, source, parts['keep']), ('complete method: ' + SETUP, source, parts['setup'])]
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert parts[which].count(old) == 1, args.mutation
    parts[which] = parts[which].replace(old, new)

# Every toolbar of setupToolbar goes through the function (read from the production method).
setup = parts['setup']
direct = re.findall(r'^\s*\[\[?[^\n]*setToolbar:', setup, re.M)
kept = [w for w in WINDOWS if re.search(r'TSSetToolbarKeepingFrame\(\s*(\(NSWindow \*\))?' + re.escape(w), setup)]
setup_ok = not direct and len(kept) == len(WINDOWS)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
static int failures;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }
KEEPFUNCTION

@interface Delegate : NSObject <NSToolbarDelegate>
@end
@implementation Delegate
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)t { return @[@"one"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)t { return @[@"one"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)t itemForItemIdentifier:(NSString *)i willBeInsertedIntoToolbar:(BOOL)f {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:i]; item.label = @"One"; return item;
}
@end

// A window of a document as it opens: the frame from its saved place, then the toolbar.
static NSWindow *opened(NSString *autosaveName, Delegate *delegate, BOOL keep) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 90, 600, 500)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    w.toolbarStyle = NSWindowToolbarStyleExpanded;
    // As the nib does: the saved frame, then the name that saves it again.
    [w setFrameUsingName:autosaveName force:YES];
    [w setFrameAutosaveName:autosaveName];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:[@"Test-" stringByAppendingString:autosaveName]];
    toolbar.delegate = delegate;
    if (keep) TSSetToolbarKeepingFrame(w, toolbar); else [w setToolbar:toolbar];
    return w;
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    Delegate *delegate = [Delegate new];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *saved = @"80 90 600 300 0 0 1440 900 ";
    for (NSNumber *keep in @[@NO, @YES]) {
        NSString *name = keep.boolValue ? @"KeptWindow" : @"PlainWindow";
        [defaults setObject:saved forKey:[@"NSWindow Frame " stringByAppendingString:name]];
        NSMutableArray *heights = [NSMutableArray array];
        for (int i = 0; i < 3; i++) {
            NSWindow *w = opened(name, delegate, keep.boolValue);
            // The frame is saved again as the notifications of the change come.
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
            [w saveFrameUsingName:name];
            [heights addObject:@(NSHeight(w.frame))];
            check(w.toolbar != nil && !w.isVisible, @"fixture: the window has its toolbar and is not shown");
            [w setFrameAutosaveName:@""];
        }
        NSString *after = [defaults stringForKey:[@"NSWindow Frame " stringByAppendingString:name]];
        if (!keep.boolValue)
            // Saved again, the taller frame made the next window taller still (seen on macOS 26 with the
            // real application, 44 points for each document opened).
            check([heights.firstObject doubleValue] > 300,
                  [NSString stringWithFormat:@"fixture: added directly, the toolbar makes the window taller than it was saved (%@)", [heights componentsJoinedByString:@", "]]);
        else {
            check([heights isEqual:@[@300, @300, @300]], [NSString stringWithFormat:@"opened three times, the window keeps the height it was saved with (%@)", [heights componentsJoinedByString:@", "]]);
            check([after isEqual:saved], [NSString stringWithFormat:@"and the saved frame stays as it was (%@)", after]);
        }
    }
    {   NSWindow *w = opened(@"Unchanged", delegate, YES);
        NSRect frame = w.frame;
        TSSetToolbarKeepingFrame(nil, nil);
        check(NSEqualRects(frame, w.frame), @"no window: nothing happens");
    }
    check(SETUPOK, @"setupToolbar gives each of the five windows its toolbar through TSSetToolbarKeepingFrame");
    if (failures) return 1;
    puts("PASS: adding the toolbar keeps the frame of the windows of a document");
} return 0; }
'''
program = program.replace('KEEPFUNCTION', parts['keep']).replace('SETUPOK', 'YES' if setup_ok else 'NO')
verify_embedded(program, fragments[:1] if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-toolbar-keeps-frame-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text(program, encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'),
                    str(temp / 'test.m'), '-o', str(temp / 'test')], check=True)
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(temp / 'test')], timeout=60, env=environment, capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if args.mutation:
        assert result.returncode != 0, 'mutation not detected: ' + args.mutation
        print('PASS: detected mutation ' + args.mutation + ': ' + [l for l in output.splitlines() if l.startswith('FAIL')][0])
    else:
        print(output)
        result.check_returncode()
