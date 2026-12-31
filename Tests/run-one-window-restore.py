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
DRAWER = '- (void)restoreDrawerOpen:(BOOL)open'
MOVE_CALL = '        [self restoreUseOfFullSplitWindow: oneWindow];\n'
FRAME_CALL = '            [(oneWindow ? fullSplitWindow : self.pdfKitWindow) setFrameFromString: [coder decodeObjectOfClass:[NSString class] forKey: frameKey]];\n'
CALL = ('    if ([coder containsValueForKey:@"ForFullSplitWindow"]) {\n'
        '        BOOL oneWindow = [coder decodeBoolForKey:@"ForFullSplitWindow"];\n' + MOVE_CALL +
        '        // The window is at its place before the drawer opens on the side with room.\n'
        '        NSString *frameKey = oneWindow ? @"SplitWindow" : @"TeXShopPDFWindow";\n'
        '        if ([coder containsValueForKey: frameKey])\n' + FRAME_CALL +
        '    }\n')
DRAWER_START = '    tabPreference = [SUD integerForKey:OpenAsTabsKey];'
MUTATIONS = {
    'saved-choice-ignored': ('call', MOVE_CALL, ''),
    # The drawer chose its side by the place the settings gave the window.
    'frame-not-before-drawer': ('call', FRAME_CALL, '            ;\n'),
    'other-window-placed': ('call', 'oneWindow ? fullSplitWindow : self.pdfKitWindow', 'oneWindow ? self.pdfKitWindow : fullSplitWindow'),
    # The drawer was put out first, and the move took it in again.
    'drawer-before-move': ('call', None, None),
    'one-window-not-restored': ('move', '        [self doMove: self];\n', ''),
    'separate-not-restored': ('move', '        [self doSeparateWindows: self];\n', ''),
    'source-window-left-showing': ('move', '            [self performSelector: @selector(hideTextWindow) withObject: self afterDelay: .1];\n', '            ;\n'),
    'source-window-hidden-later': ('move', '        [NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(hideTextWindow) object: self];\n', ''),
    'tabs-moved': ('move', '        if (self.useTabs || self.useTabsWithFiles)\n            return;\n', ''),
    'pdf-only-moved': ('move', ' || skipTextWindow', ''),
    # The first audit: a drawer put out by PreviewDrawerOpen was opened again before it was in, and
    # stayed on the hidden Preview window.
    'drawer-opened-before-in': ('drawer', ' && myDrawer.state != NSDrawerClosedState) {', ' && NO) {'),
    'drawer-in-left-in': ('drawer', '                TSDrawerOpenRestored(drawer);\n', ''),
    'opening-taken-for-in': ('call', ' || drawerState == NSDrawerOpeningState', ''),
    'side-not-restored': ('drawer', '        TSDrawerOpenRestored(myDrawer);\n', '        [myDrawer open];\n'),
    # The second audit: the waiting outlived a toggle of the toolbar and opened the drawer at its next close.
    'waiting-outlives-toolbar': ('drawer', 'usingBlock: ^(NSNotification *note) { stopWaiting(); }];', 'usingBlock: ^(NSNotification *note) { }];'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin1')

move_text = method(source, MOVE)
drawer_text = method(source, DRAWER)
# From the call through the end of the drawer's block in restoreStateWithCoder:.
assert source.count(CALL) == 1 and source.count(DRAWER_START) == 1
start = source.index(CALL)
drawer = source.index(DRAWER_START, start)
assert source[start + len(CALL):drawer].strip() == '[self.pdfKitWindow restoreDrawerContentsWithCoder: coder];', \
    'the call no longer comes right before the width of the drawer and the drawer'
end = source.index('\n    }\n', drawer) + len('\n    }\n')
restore_text = source[start:end]
fragments = [('complete method: ' + MOVE, source, move_text), ('complete method: ' + DRAWER, source, drawer_text), ('statements: restoreStateWithCoder: (windows and drawer)', source, restore_text)]
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    if args.mutation == 'drawer-before-move':
        restore_text = restore_text.replace(CALL, '', 1) + CALL
    elif which == 'drawer':
        assert drawer_text.count(old) == 1, args.mutation
        drawer_text = drawer_text.replace(old, new)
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
static int failures;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }

// The drawer, as NSDrawer behaves (checked with the real one): opening and closing take a moment; a
// new parent window given while it is not in waits until it is in. Opening it again before that keeps
// it on its old window, and the new one is taken at the next time it is in. Starting to open posts
// NSDrawerWillOpenNotification, being in NSDrawerDidCloseNotification.
@interface TestDrawer : NSObject
@property NSInteger state;
@property (weak) NSWindow *parentWindow;
@property (weak) NSWindow *waitingParent;
// Opened by the production code on the side it was on, and where the window was then.
@property NSInteger restoredOpenings;
@property NSRect frameThen;
- (void)open; - (void)close; - (void)toggle:(id)sender;
@end
@implementation TestDrawer
- (void)finish {
    if (self.state == NSDrawerOpeningState) self.state = NSDrawerOpenState;
    else if (self.state == NSDrawerClosingState) {
        self.state = NSDrawerClosedState;
        if (self.waitingParent) { self.parentWindow = self.waitingParent; self.waitingParent = nil; }
        [[NSNotificationCenter defaultCenter] postNotificationName:NSDrawerDidCloseNotification object:self];
    }
}
- (void)later { [self performSelector:@selector(finish) withObject:nil afterDelay:.05]; }
- (void)open {
    if (self.state == NSDrawerOpenState || self.state == NSDrawerOpeningState) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(finish) object:nil];
    self.state = NSDrawerOpeningState; [self later];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSDrawerWillOpenNotification object:self];
}
- (void)close {
    if (self.state == NSDrawerClosedState || self.state == NSDrawerClosingState) return;
    self.state = NSDrawerClosingState; [self later];
}
- (void)toggle:(id)sender { if (self.state == NSDrawerOpenState || self.state == NSDrawerOpeningState) [self close]; else [self open]; }
- (void)setParent:(NSWindow *)window { if (self.state == NSDrawerClosedState) self.parentWindow = window; else self.waitingParent = window; }
@end

// The side is chosen in TSDrawerSide.m, which run-drawer-side.py checks.
static void TSDrawerOpenRestored(TestDrawer *drawer) {
    drawer.restoredOpenings++;
    drawer.frameThen = drawer.parentWindow.frame;
    [drawer open];
}

// The width and the pane of the drawer (#122) are checked in run-preview-restore-state.py.
@interface NSWindow (DrawerContents)
- (void)restoreDrawerContentsWithCoder:(NSCoder *)coder;
@end
@implementation NSWindow (DrawerContents)
- (void)restoreDrawerContentsWithCoder:(NSCoder *)coder {}
@end

@interface TSDocument : NSObject {
@public
    BOOL useFullSplitWindow, skipTextWindow, _externalEditor, PDFfromKit;
    TestDrawer *myDrawer;
    NSWindow *fullSplitWindow;
    NSMutableArray *calls;
}
@property BOOL useTabs, useTabsWithFiles;
@property NSWindow *pdfKitWindow;
@end
@implementation TSDocument
- (instancetype)init {
    if ((self = [super init])) {
        PDFfromKit = YES; myDrawer = [TestDrawer new]; calls = [NSMutableArray array];
        fullSplitWindow = [NSWindow new]; self.pdfKitWindow = [NSWindow new];
        myDrawer.parentWindow = self.pdfKitWindow;
    }
    return self;
}
// As the real ones: they take the drawer in and give it the window that shows the Preview.
- (void)doMove:(id)sender {
    [calls addObject:@"doMove"];
    if (myDrawer.state == NSDrawerOpenState) [myDrawer toggle:self];
    [myDrawer close];
    useFullSplitWindow = YES;
    [myDrawer setParent:fullSplitWindow];
}
- (void)doSeparateWindows:(id)sender {
    [calls addObject:@"doSeparateWindows"];
    if (myDrawer.state == NSDrawerOpenState) [myDrawer toggle:self];
    useFullSplitWindow = NO;
    [myDrawer setParent:self.pdfKitWindow];
}
- (void)hideTextWindow { [calls addObject:@"hideTextWindow"]; }
MOVEMETHOD
DRAWERMETHOD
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
static TSDocument *opened(BOOL bySetting) {
    TSDocument *d = [TSDocument new];
    if (bySetting) {
        d->myDrawer.parentWindow = d->fullSplitWindow;
        d->useFullSplitWindow = YES;
        [d performSelector:@selector(hideTextWindow) withObject:d afterDelay:.1];
    }
    return d;
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    [SUD setInteger:0 forKey:OpenAsTabsKey];

    {   TSDocument *d = opened(NO);
        [d restoreWindowsWithCoder:state(@YES, NSDrawerOpenState)]; pump();
        check([d->calls isEqual:@[@"doMove", @"hideTextWindow"]] && d->useFullSplitWindow,
              [NSString stringWithFormat:@"saved in one window, the setting separate: back in one window, the source window hidden (%@)", d->calls]);
        check(d->myDrawer.state == NSDrawerOpenState && d->myDrawer.parentWindow == d->fullSplitWindow, @"the drawer that was out is out again in one window");
    }
    {   TSDocument *d = opened(YES);
        [d restoreWindowsWithCoder:state(@NO, NSDrawerOpenState)]; pump();
        check([d->calls isEqual:@[@"doSeparateWindows"]] && !d->useFullSplitWindow,
              [NSString stringWithFormat:@"saved in separate windows, the setting one window: separate windows, the source window stays (%@)", d->calls]);
        check(d->myDrawer.state == NSDrawerOpenState && d->myDrawer.parentWindow == d.pdfKitWindow, @"the drawer that was out is out again in separate windows");
    }
    {   // The second audit: the toolbar opens the drawer while the restore waits for it to be in; closed
        // afterwards, it stays in, and opened again it is on the window that is shown.
        TSDocument *d = opened(NO);
        [d->myDrawer open]; pump();
        [d restoreWindowsWithCoder:state(@YES, NSDrawerOpenState)];
        [d->myDrawer toggle:nil]; pump();
        [d->myDrawer close]; pump();
        check(d->myDrawer.state == NSDrawerClosedState, @"the toolbar opens the drawer while the restore waits: closed afterwards, it stays in");
        [d->myDrawer open]; pump();
        check(d->myDrawer.state == NSDrawerOpenState && d->myDrawer.parentWindow == d->fullSplitWindow, @"and opened again, it is on the window that is shown");
    }
    // The hidden setting PreviewDrawerOpen puts the drawer out as the Preview opens, before the restore.
    for (NSString *when in @[@"opening", @"out"]) for (NSNumber *one in @[@YES, @NO]) for (NSNumber *saved in @[@YES, @NO]) {
        TSDocument *d = opened(!one.boolValue);
        [d->myDrawer open];
        if ([when isEqual:@"out"]) pump();
        [d restoreWindowsWithCoder:state(one, saved.boolValue ? NSDrawerOpenState : NSDrawerClosedState)]; pump();
        NSWindow *window = one.boolValue ? d->fullSplitWindow : d.pdfKitWindow;
        check(d->myDrawer.parentWindow == window && d->myDrawer.state == (saved.boolValue ? NSDrawerOpenState : NSDrawerClosedState),
              [NSString stringWithFormat:@"drawer %@ at start, back in %@, saved %@: %@ on the window that is shown",
               when, one.boolValue ? @"one window" : @"separate windows", saved.boolValue ? @"out" : @"in", saved.boolValue ? @"out" : @"in"]);
    }
    {   TSDocument *d = opened(YES);
        [d restoreWindowsWithCoder:state(@YES, NSDrawerClosedState)]; pump();
        check([d->calls isEqual:@[@"hideTextWindow"]], [NSString stringWithFormat:@"already in one window: nothing moves (%@)", d->calls]);
        d = opened(NO);
        [d restoreWindowsWithCoder:state(@NO, NSDrawerClosedState)]; pump();
        check(d->calls.count == 0, @"already in separate windows: nothing moves");
    }
    {   TSDocument *d = opened(NO);
        [d restoreWindowsWithCoder:state(nil, NSDrawerClosedState)]; pump();
        check(d->calls.count == 0, @"a state without the choice: the setting stays");
    }
    for (NSString *why in @[@"tabs", @"tabs with files", @"PDF by itself", @"external editor", @"no Preview"]) {
        TSDocument *d = opened(NO);
        if ([why isEqual:@"tabs"]) d.useTabs = YES;
        if ([why isEqual:@"tabs with files"]) d.useTabsWithFiles = YES;
        if ([why isEqual:@"PDF by itself"]) d->skipTextWindow = YES;
        if ([why isEqual:@"external editor"]) d->_externalEditor = YES;
        if ([why isEqual:@"no Preview"]) d->PDFfromKit = NO;
        [d restoreWindowsWithCoder:state(@YES, NSDrawerClosedState)]; pump();
        check(d->calls.count == 0, [NSString stringWithFormat:@"%@: not moved into one window, as the setting would not", why]);
    }
    for (NSNumber *one in @[@YES, @NO]) {
        TSDocument *d = opened(NO);
        [d restoreWindowsWithCoder:state(one, NSDrawerOpeningState)]; pump();
        check(d->myDrawer.state == NSDrawerOpenState, @"a drawer that was opening as TeXShop quit is out again");
    }
    // The window is where it was before the drawer opens, which chooses its side by the room there.
    for (NSNumber *one in @[@YES, @NO]) {
        TSDocument *d = opened(one.boolValue);
        NSWindow *shown = one.boolValue ? d->fullSplitWindow : d.pdfKitWindow, *other = one.boolValue ? d.pdfKitWindow : d->fullSplitWindow;
        shown.styleMask |= NSWindowStyleMaskResizable;
        NSRect visible = NSScreen.mainScreen.visibleFrame, untouched = other.frame;
        NSWindow *kept = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(visible) + 120, NSMinY(visible) + 90, 420, 330) styleMask:shown.styleMask backing:NSBackingStoreBuffered defer:YES];
        NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
        [a encodeBool:one.boolValue forKey:@"ForFullSplitWindow"];
        [a encodeInteger:NSDrawerOpenState forKey:@"TeXShopDrawerState"];
        [a encodeObject:kept.stringWithSavedFrame forKey:one.boolValue ? @"SplitWindow" : @"TeXShopPDFWindow"];
        [a finishEncoding];
        NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:a.encodedData error:NULL];
        [d restoreWindowsWithCoder:u]; pump();
        check(d->myDrawer.restoredOpenings == 1 && NSEqualRects(d->myDrawer.frameThen, kept.frame) && NSEqualRects(other.frame, untouched),
              [NSString stringWithFormat:@"%@: the window is at its place as the drawer opens (%@, saved %@)", one.boolValue ? @"one window" : @"separate windows",
               NSStringFromRect(d->myDrawer.frameThen), NSStringFromRect(kept.frame)]);
    }
    if (failures) return 1;
    puts("PASS: a source comes back in one window or in separate windows as it was, with its drawer");
} return 0; }
'''
program = program.replace('MOVEMETHOD', move_text).replace('DRAWERMETHOD', drawer_text).replace('RESTORESTATEMENTS', restore_text)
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
