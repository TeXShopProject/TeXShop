#!/usr/bin/env python3
"""Check that a source comes back in one window, or in separate windows, as it was when TeXShop quit (#71).

Up to 6.00 RC5 the restorable state of a source recorded whether it was in one window, but on the next
launch only Settings › General decided: a document the user had moved into one window came back in
separate windows, and one the user had moved out of it came back in one window when the setting asked
for that. Now the saved choice wins; the setting decides only for documents without a saved state.

The production code runs unchanged in a stand-in document: the method that moves the document, and
the statements of restoreStateWithCoder: that call it before they put the drawer out, so that the move,
which closes the drawer, does not take it in again. The stand-in's Use One Window and Use Separate
Windows record the call and close the drawer as the real ones do. macOS's own part, which reopens the
document and calls restoreStateWithCoder:, was checked on macOS 26 with the real application.
--mutation NAME leaves out one part (see MUTATIONS); the harness must then fail.
"""
import argparse
import os
import subprocess
import tempfile
from pathlib import Path
from production_fragments import method, verify_embedded

MOVE = '- (void)restoreUseOfFullSplitWindow:(BOOL)oneWindow'
CALL = ('    if ([coder containsValueForKey:@"ForFullSplitWindow"])\n'
        '        [self restoreUseOfFullSplitWindow: [coder decodeBoolForKey:@"ForFullSplitWindow"]];\n')
DRAWER_START = '    if (atLeastSierra)\n    {\n        tabPreference = [SUD integerForKey:OpenAsTabsKey];'
MUTATIONS = {
    'saved-choice-ignored': ('call', CALL, ''),
    # The drawer was put out first, and the move took it in again.
    'drawer-before-move': ('call', None, None),
    'one-window-not-restored': ('move', '        [self doMove: self];\n', ''),
    'separate-not-restored': ('move', '        [self doSeparateWindows: self];\n', ''),
    'source-window-left-showing': ('move', '            [self performSelector: @selector(hideTextWindow) withObject: self afterDelay: .1];\n', '            ;\n'),
    'source-window-hidden-later': ('move', '        [NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(hideTextWindow) object: self];\n', ''),
    'tabs-moved': ('move', '        if (self.useTabs || self.useTabsWithFiles)\n            return;\n', ''),
    'pdf-only-moved': ('move', ' || skipTextWindow', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin1')

move_text = method(source, MOVE)
# From the call through the end of the drawer's block in restoreStateWithCoder:.
assert source.count(CALL) == 1 and source.count(DRAWER_START) == 1
start = source.index(CALL)
drawer = source.index(DRAWER_START, start)
assert source[start + len(CALL):drawer].strip() == '', 'the call no longer comes right before the drawer'
end = source.index('\n    }\n', drawer) + len('\n    }\n')
restore_text = source[start:end]
fragments = [('complete method: ' + MOVE, source, move_text), ('statements: restoreStateWithCoder: (windows and drawer)', source, restore_text)]
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    if args.mutation == 'drawer-before-move':
        restore_text = restore_text.replace(CALL, '', 1) + CALL
    elif which == 'call':
        assert restore_text.count(old) == 1, args.mutation
        restore_text = restore_text.replace(old, new)
    else:
        assert move_text.count(old) == 1, args.mutation
        move_text = move_text.replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *OpenAsTabsKey = @"OpenAsTabs";
static BOOL atLeastSierra = YES;
static int failures;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }

// The drawer: open and closed only, as the document uses it here.
@interface TestDrawer : NSObject
@property NSInteger state;
- (void)open; - (void)close;
@end
@implementation TestDrawer
- (void)open { self.state = NSDrawerOpenState; }
- (void)close { self.state = NSDrawerClosedState; }
@end

@interface TestDocument : NSObject {
@public
    BOOL useFullSplitWindow, skipTextWindow, _externalEditor, PDFfromKit;
    TestDrawer *myDrawer;
    NSMutableArray *calls;
}
@property BOOL useTabs, useTabsWithFiles;
@end
@implementation TestDocument
- (instancetype)init { if ((self = [super init])) { PDFfromKit = YES; myDrawer = [TestDrawer new]; calls = [NSMutableArray array]; } return self; }
// As the real ones: they take the drawer in.
- (void)doMove:(id)sender { [calls addObject:@"doMove"]; [myDrawer close]; useFullSplitWindow = YES; }
- (void)doSeparateWindows:(id)sender { [calls addObject:@"doSeparateWindows"]; [myDrawer close]; useFullSplitWindow = NO; }
- (void)hideTextWindow { [calls addObject:@"hideTextWindow"]; }
MOVEMETHOD
- (void)restoreWindowsWithCoder:(NSCoder *)coder
{
    NSInteger drawerState, tabPreference;
RESTORESTATEMENTS
}
@end

static NSKeyedUnarchiver *state(NSNumber *oneWindow, NSInteger drawer) {
    NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
    if (oneWindow) [a encodeBool:oneWindow.boolValue forKey:@"ForFullSplitWindow"];
    [a encodeInteger:drawer forKey:@"TeXShopDrawerState"];
    [a finishEncoding];
    NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:a.encodedData error:NULL];
    u.requiresSecureCoding = YES;
    return u;
}
static void pump(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]]; }
// A document as it opens: in one window when the setting asks for it, with the source window to be
// hidden a moment later, as windowControllerDidLoadNib does.
static TestDocument *opened(BOOL bySetting) {
    TestDocument *d = [TestDocument new];
    if (bySetting) {
        d->useFullSplitWindow = YES;
        [d performSelector:@selector(hideTextWindow) withObject:d afterDelay:.1];
    }
    return d;
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    [SUD setInteger:0 forKey:OpenAsTabsKey];

    {   TestDocument *d = opened(NO);
        [d restoreWindowsWithCoder:state(@YES, NSDrawerOpenState)]; pump();
        check([d->calls isEqual:@[@"doMove", @"hideTextWindow"]] && d->useFullSplitWindow,
              [NSString stringWithFormat:@"saved in one window, the setting separate: back in one window, the source window hidden (%@)", d->calls]);
        check(d->myDrawer.state == NSDrawerOpenState, @"the drawer that was out is out again in one window");
    }
    {   TestDocument *d = opened(YES);
        [d restoreWindowsWithCoder:state(@NO, NSDrawerOpenState)]; pump();
        check([d->calls isEqual:@[@"doSeparateWindows"]] && !d->useFullSplitWindow,
              [NSString stringWithFormat:@"saved in separate windows, the setting one window: separate windows, the source window stays (%@)", d->calls]);
        check(d->myDrawer.state == NSDrawerOpenState, @"the drawer that was out is out again in separate windows");
    }
    {   TestDocument *d = opened(YES);
        [d restoreWindowsWithCoder:state(@YES, NSDrawerClosedState)]; pump();
        check([d->calls isEqual:@[@"hideTextWindow"]], [NSString stringWithFormat:@"already in one window: nothing moves (%@)", d->calls]);
        d = opened(NO);
        [d restoreWindowsWithCoder:state(@NO, NSDrawerClosedState)]; pump();
        check(d->calls.count == 0, @"already in separate windows: nothing moves");
    }
    {   TestDocument *d = opened(NO);
        [d restoreWindowsWithCoder:state(nil, NSDrawerClosedState)]; pump();
        check(d->calls.count == 0, @"a state without the choice: the setting stays");
    }
    for (NSString *why in @[@"tabs", @"tabs with files", @"PDF by itself", @"external editor", @"no Preview"]) {
        TestDocument *d = opened(NO);
        if ([why isEqual:@"tabs"]) d.useTabs = YES;
        if ([why isEqual:@"tabs with files"]) d.useTabsWithFiles = YES;
        if ([why isEqual:@"PDF by itself"]) d->skipTextWindow = YES;
        if ([why isEqual:@"external editor"]) d->_externalEditor = YES;
        if ([why isEqual:@"no Preview"]) d->PDFfromKit = NO;
        [d restoreWindowsWithCoder:state(@YES, NSDrawerClosedState)]; pump();
        check(d->calls.count == 0, [NSString stringWithFormat:@"%@: not moved into one window, as the setting would not", why]);
    }
    if (failures) return 1;
    puts("PASS: a source comes back in one window or in separate windows as it was, with its drawer");
} return 0; }
'''
program = program.replace('MOVEMETHOD', move_text).replace('RESTORESTATEMENTS', restore_text)
verify_embedded(program, fragments if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-one-window-restore-') as directory:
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
