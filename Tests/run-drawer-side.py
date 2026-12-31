#!/usr/bin/env python3
"""Check that the drawer's toolbar button shows the side the drawer opens on, and follows the window (#102).

TSDrawerSide.m is compiled unchanged into an isolated harness, without launching TeXShop. Its windows are never
put on screen: a window that is not shown still has a frame on a screen, and AppKit chooses the side of its drawer
from that frame. The harness moves the window next to the left and the right edge of the main screen and checks that
the button shows the side -[NSDrawer edge] gives: the right side by the left edge of the screen, the left side by
the right edge, and the side last chosen in between. The button also follows a resize, a drawer moved to another
window (as to the single window and back), and the opening and closing of the drawer; a button without a drawer
shows the left side; a move of another window leaves the button alone. The source is also checked: the toolbar item
of the drawer is tracked with the drawer of the document's Preview, and starts with the left side.
The document calls TSDrawerSideRefresh right after it moves the drawer, since the window it goes to came to the
front before it had the drawer.
On the next launch a drawer opens on the side it was on (TSDrawerOpenRestored), in full screen as well, and on the
other side when there is room only there. A drawer already out on the other side, as with the hidden setting
PreviewDrawerOpen, is taken in first.
--mutation restored-side-ignored, no-room-ignored, border-ignored, full-screen-by-room, kept-for-later,
out-already-ignored, room-ignored-while-out and waits-for-ever each break one part of that; no-move drops the window-moved notification, no-key the window-became-key one, no-refresh empties
TSDrawerSideRefresh, no-document-refresh drops the call after the move to the single window, no-filter shows every
button again for any window, right-for-left swaps the symbols. The test must then fail.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from pathlib import Path
from source_tree import include_args, source_file

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['no-move', 'no-key', 'no-refresh', 'no-document-refresh', 'no-filter', 'right-for-left',
                                           'restored-side-ignored', 'no-room-ignored', 'full-screen-by-room', 'kept-for-later',
                                           'border-ignored', 'out-already-ignored', 'waits-for-ever', 'room-ignored-while-out'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

side_source = source_file(root, 'TSDrawerSide.m').read_text(encoding='utf-8')
toolbar = source_file(root, 'TSToolbarController.m').read_text(encoding='utf-8')
project = (root / 'TeXShop.xcodeproj/project.pbxproj').read_text(encoding='utf-8')

# The toolbar item of the drawer starts with the left side and is tracked with the drawer of the Preview.
item_start = toolbar.index('if ([itemIdent isEqual: kDrawerKKTID])')
item_code = toolbar[item_start:toolbar.index('return item;', item_start)]
assert 'symbolName: TSDrawerSideSymbolName(NSMinXEdge)' in item_code, 'the drawer item does not start with the left side'
assert 'TSDrawerSideTrackToolbarItem(item, ' in item_code and '[document pdfKitView]' in item_code \
    and '[(MyPDFKitView *)view drawer]' in item_code, 'the drawer item is not tracked with the drawer of the Preview'
assert 'TSDrawerSide.m in Sources' in project, 'TSDrawerSide.m is not built'
# The document shows the side again right after it moves the drawer to the single window and back.
document = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')
if args.mutation == 'no-document-refresh':
    document = replace_counted(document, '[myDrawer setParentWindow: fullSplitWindow];\n            // The single window came to the front before it had the drawer (#102).\n            TSDrawerSideRefresh(myDrawer);\n',
                               '[myDrawer setParentWindow: fullSplitWindow];\n', args.mutation)
moves = document.count('setParentWindow:')
refreshed = document.count('setParentWindow: fullSplitWindow];\n            // The single window came to the front before it had the drawer (#102).\n            TSDrawerSideRefresh(myDrawer);\n') \
    + document.count('setParentWindow: self.pdfKitWindow];\n            // The Preview window came to the front before it had the drawer again (#102).\n            TSDrawerSideRefresh(myDrawer);\n')
if moves != 2 or refreshed != 2:
    print(f'FAIL: the document moves the drawer {moves} times and shows its side again after {refreshed} of them, not 2 and 2')
    if args.mutation == 'no-document-refresh':
        print('PASS: detected mutation no-document-refresh')
        sys.exit(0)
    sys.exit(1)
if args.mutation == 'no-document-refresh':
    sys.exit('FAIL: mutation no-document-refresh was not detected')
print('PASS: the toolbar item of the drawer starts with the left side and is tracked with the drawer of the Preview')

if args.mutation == 'no-move':
    side_source = replace_counted(side_source, '@[NSWindowDidMoveNotification, ', '@[', args.mutation)
if args.mutation == 'no-key':
    side_source = replace_counted(side_source, ' NSWindowDidBecomeKeyNotification,', '', args.mutation)
if args.mutation == 'no-refresh':
    side_source = replace_counted(side_source, '    TSDrawerSideUpdateFor(drawer);\n', '', args.mutation)
if args.mutation == 'no-filter':
    side_source = replace_counted(side_source, '(drawer == nil || object != drawer.parentWindow)', 'NO', args.mutation)
if args.mutation == 'right-for-left':
    side_source = replace_counted(side_source, '@"sidebar.right" : @"sidebar.left"', '@"sidebar.left" : @"sidebar.right"', args.mutation)

if args.mutation == 'restored-side-ignored':
    side_source = replace_counted(side_source, '        [drawer openOnEdge:TSDrawerEdgeWithRoom((NSDrawer *_Nonnull)drawer, edge)];\n', '        [drawer open];\n', args.mutation)
if args.mutation == 'no-room-ignored':
    side_source = replace_counted(side_source, '        return other;\n', '        ;\n', args.mutation)
if args.mutation == 'full-screen-by-room':
    side_source = replace_counted(side_source, '    if (!fullScreen && ', '    if (', args.mutation)
if args.mutation == 'border-ignored':
    side_source = replace_counted(side_source, 'TSDrawerBorder = 11', 'TSDrawerBorder = 0', args.mutation)
if args.mutation == 'out-already-ignored':
    side_source = replace_counted(side_source, 'if (drawer.edge == TSDrawerEdgeWithRoom((NSDrawer *_Nonnull)drawer, edge)) {', 'if (YES) {', args.mutation)
if args.mutation == 'room-ignored-while-out':
    side_source = replace_counted(side_source, 'if (drawer.edge == TSDrawerEdgeWithRoom((NSDrawer *_Nonnull)drawer, edge)) {', 'if (drawer.edge == edge) {', args.mutation)
if args.mutation == 'waits-for-ever':
    side_source = replace_counted(side_source, 'usingBlock:^(NSNotification *note) { stopWaiting(); }];', 'usingBlock:^(NSNotification *note) { }];', args.mutation)
if args.mutation == 'kept-for-later':
    side_source = replace_counted(side_source, 'TSDrawerRestoredEdgeKey, nil, OBJC', 'TSDrawerRestoredEdgeKey, kept, OBJC', args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TSDrawerSide.h"
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// The symbol each image was made from.
static NSMapTable<NSImage *, NSString *> *Symbols;
static IMP OriginalSymbolImage;
static NSImage *RecordSymbolImage(id self, SEL _cmd, NSString *name, NSString *description) {
    NSImage *image = ((NSImage *(*)(id, SEL, NSString *, NSString *))OriginalSymbolImage)(self, _cmd, name, description);
    if (image) [Symbols setObject:name forKey:image];
    return image;
}
static NSString *Shown(NSToolbarItem *item) { return [Symbols objectForKey:item.image] ?: @"(none)"; }
static NSString *Expected(NSDrawer *drawer) { return drawer.edge == NSMaxXEdge ? @"sidebar.right" : @"sidebar.left"; }
static void Check(BOOL ok, const char *what) { if (!ok) { printf("FAIL: %s\n", what); fflush(stdout); exit(1); } }

// Records how it is opened; a drawer opens only on screen.
@interface RecordingDrawer : NSDrawer
@property NSMutableArray *openings;
@property NSNumber *outOn;  // the side it is already out on
@property NSInteger outState;
@end
@implementation RecordingDrawer
- (NSInteger)state { return self.outOn ? self.outState : NSDrawerClosedState; }
- (NSRectEdge)edge { return self.outOn ? self.outOn.unsignedIntegerValue : super.edge; }
- (void)close { [self.openings addObject:@"close"]; }
- (void)open { [self.openings addObject:@"open"]; }
- (void)openOnEdge:(NSRectEdge)edge { [self.openings addObject:edge == NSMinXEdge ? @"left" : edge == NSMaxXEdge ? @"right" : @"other"]; }
@end
@interface FullScreenWindow : NSWindow
@end
@implementation FullScreenWindow
- (NSWindowStyleMask)styleMask { return super.styleMask | NSWindowStyleMaskFullScreen; }
@end
static NSString *Restored(NSWindow *window, NSNumber *edge) {
    RecordingDrawer *drawer = [[RecordingDrawer alloc] initWithContentSize:NSMakeSize(200, 400) preferredEdge:NSMinXEdge];
    drawer.openings = [NSMutableArray array];
    drawer.parentWindow = window;
    if (edge) TSDrawerKeepRestoredEdge(drawer, edge.unsignedIntegerValue);
    TSDrawerOpenRestored(drawer);
    // Once only: afterwards AppKit chooses again.
    TSDrawerOpenRestored(drawer);
    Check(drawer.openings.count == 2 && [drawer.openings[1] isEqual:@"open"], "the restored side is used once");
    return drawer.openings[0];
}

// Already out as the state is restored; it is in a moment after close.
static NSArray *RestoredWhileOut(NSWindow *window, NSRectEdge outOn, NSInteger state, NSRectEdge kept, BOOL opensMeanwhile) {
    RecordingDrawer *drawer = [[RecordingDrawer alloc] initWithContentSize:NSMakeSize(200, 400) preferredEdge:NSMinXEdge];
    drawer.openings = [NSMutableArray array]; drawer.parentWindow = window;
    drawer.outOn = @(outOn); drawer.outState = state;
    TSDrawerKeepRestoredEdge(drawer, kept);
    TSDrawerOpenRestored(drawer);
    if (opensMeanwhile) [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    drawer.outOn = nil;
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];
    return drawer.openings;
}

static NSWindow *Window(void) {
    // Never shown: no window of the test is put on screen.
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 500) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered defer:YES];
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    Symbols = [NSMapTable weakToStrongObjectsMapTable];
    Method method = class_getClassMethod([NSImage class], @selector(imageWithSystemSymbolName:accessibilityDescription:));
    OriginalSymbolImage = method_setImplementation(method, (IMP)RecordSymbolImage);

    NSScreen *screen = NSScreen.mainScreen;
    if (screen == nil) { printf("ERROR: no screen\n"); return 3; }
    NSRect visible = screen.visibleFrame;
    NSWindow *window = Window(), *other = Window(), *single = Window();
    Check(!window.visible && !other.visible && !single.visible, "the windows of the test are not on screen");
    NSDrawer *drawer = [[NSDrawer alloc] initWithContentSize:NSMakeSize(200, 400) preferredEdge:NSMinXEdge];
    drawer.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
    drawer.parentWindow = window;
    __block NSDrawer *current = drawer;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:@"DrawerKIT"];
    item.image = [NSImage imageWithSystemSymbolName:@"sidebar.left" accessibilityDescription:@"ToggleDrawer"];
    CGFloat y = NSMidY(visible) - 250;

    // By the left edge of the screen there is no room on the left: the right side.
    [window setFrameOrigin:NSMakePoint(NSMinX(visible) + 20, y)];
    TSDrawerSideTrackToolbarItem(item, ^NSDrawer *{ return current; });
    Check(drawer.edge == NSMaxXEdge, "AppKit opens the drawer on the right by the left edge of the screen");
    Check([Shown(item) isEqual:@"sidebar.right"], "the button shows the right side at once");
    Check([item.image.accessibilityDescription isEqual:@"ToggleDrawer"], "the button keeps its description");

    // Moved by the right edge: the left side.
    [window setFrameOrigin:NSMakePoint(NSMaxX(visible) - 620, y)];
    Check(drawer.edge == NSMinXEdge, "AppKit opens the drawer on the left by the right edge of the screen");
    Check([Shown(item) isEqual:@"sidebar.left"], "the button follows the window to the right edge");
    [window setFrameOrigin:NSMakePoint(NSMinX(visible) + 20, y)];
    Check([Shown(item) isEqual:@"sidebar.right"], "the button follows the window back to the left edge");

    // In the middle both sides have room: the side chosen last, as AppKit opens it.
    [window setFrameOrigin:NSMakePoint(NSMidX(visible) - 300, y)];
    Check([Shown(item) isEqual:Expected(drawer)], "in the middle the button shows the side AppKit gives");

    // A resize that leaves no room on the right.
    [window setFrame:NSMakeRect(NSMidX(visible) - 300, y, NSMaxX(visible) - NSMidX(visible) + 290, 500) display:NO];
    Check(drawer.edge == NSMinXEdge && [Shown(item) isEqual:@"sidebar.left"], "the button follows a resize");

    // The drawer goes to the single window, by the left edge of the screen, as TSDocument does it: the window
    // comes to the front while the drawer is still on the Preview window, then gets the drawer.
    [single setFrameOrigin:NSMakePoint(NSMinX(visible) + 20, y)];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:single];
    Check([Shown(item) isEqual:@"sidebar.left"], "the single window coming to the front does not change the button");
    drawer.parentWindow = single;
    TSDrawerSideRefresh(drawer);
    Check(drawer.edge == NSMaxXEdge && [Shown(item) isEqual:@"sidebar.right"], "the button follows the drawer to the single window at once");
    // And back: the Preview window comes to the front (the source window becomes key), then gets the drawer.
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeMainNotification object:window];
    drawer.parentWindow = window;
    TSDrawerSideRefresh(drawer);
    Check([Shown(item) isEqual:@"sidebar.left"], "and back to the Preview window at once");
    // The window of the drawer becoming key asks again.
    drawer.parentWindow = single;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:single];
    Check([Shown(item) isEqual:@"sidebar.right"], "the window of the drawer becoming key shows its side");
    drawer.parentWindow = window;
    TSDrawerSideRefresh(drawer);
    Check([Shown(item) isEqual:@"sidebar.left"], "back to the Preview window");

    // Opening and closing ask again (AppKit opens it only on screen, so the notifications are posted here).
    // The drawer goes, unseen, to a window by the right edge: only the notification of the drawer tells.
    [window setFrameOrigin:NSMakePoint(NSMinX(visible) + 20, y)];
    Check([Shown(item) isEqual:@"sidebar.right"], "the button shows the right side by the left edge");
    [single setFrameOrigin:NSMakePoint(NSMaxX(visible) - 620, y)];
    drawer.parentWindow = single;
    Check([Shown(item) isEqual:@"sidebar.right"], "nothing has told the button yet");
    // Another window moving leaves the button alone.
    [other setFrameOrigin:NSMakePoint(NSMinX(visible) + 30, y)];
    Check([Shown(item) isEqual:@"sidebar.right"], "a move of another window leaves the button alone");
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];
    Check(drawer.edge == NSMinXEdge && [Shown(item) isEqual:@"sidebar.left"], "the button follows the drawer as it closes");
    [single setFrameOrigin:NSMakePoint(NSMinX(visible) + 20, y)];
    drawer.parentWindow = window;
    [window setFrameOrigin:NSMakePoint(NSMinX(visible) + 20, y)];
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    Check([Shown(item) isEqual:@"sidebar.right"], "the button follows the drawer as it opens");
    // A notification of another drawer leaves the button alone.
    NSDrawer *another = [[NSDrawer alloc] initWithContentSize:NSMakeSize(200, 400) preferredEdge:NSMinXEdge];
    [window setFrameOrigin:NSMakePoint(NSMaxX(visible) - 620, y)];
    drawer.parentWindow = single;
    NSImage *before = item.image;
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidOpenNotification object:another];
    Check(item.image == before, "a notification of another drawer leaves the button alone");
    drawer.parentWindow = window;

    // Without a drawer: the left side.
    current = nil;
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
    Check([Shown(item) isEqual:@"sidebar.left"], "a button without a drawer shows the left side");
    // The next launch: the side it was on, whichever AppKit prefers.
    [window setFrame:NSMakeRect(NSMidX(visible) - 300, y, 600, 500) display:NO];
    Check([Restored(window, @(NSMaxXEdge)) isEqual:@"right"] && [Restored(window, @(NSMinXEdge)) isEqual:@"left"], "with room on both sides the drawer comes back on its side");
    Check([Restored(window, nil) isEqual:@"open"], "without a saved side AppKit chooses");
    for (NSNumber *state in @[@(NSDrawerOpeningState), @(NSDrawerOpenState)]) {
        Check([RestoredWhileOut(window, NSMinXEdge, state.integerValue, NSMaxXEdge, NO) isEqual:@[@"close", @"right"]], "a drawer already out on the other side changes sides, once");
        Check([RestoredWhileOut(window, NSMaxXEdge, state.integerValue, NSMaxXEdge, NO) isEqual:@[@"open"]], "one already out on its side stays");
        Check([RestoredWhileOut(window, NSMinXEdge, state.integerValue, NSMaxXEdge, YES) isEqual:@[@"close"]], "one opened meanwhile is left alone");
    }
    // AppKit needs 211 points of room for contents of 200.
    [window setFrameOrigin:NSMakePoint(NSMaxX(visible) - 600 - 210, y)];
    Check([Restored(window, @(NSMaxXEdge)) isEqual:@"left"], "210 points are not enough room for the drawer with its border");
    [window setFrameOrigin:NSMakePoint(NSMaxX(visible) - 600 - 211, y)];
    Check([Restored(window, @(NSMaxXEdge)) isEqual:@"right"], "211 points are");
    [window setFrameOrigin:NSMakePoint(NSMaxX(visible) - 620, y)];
    Check([Restored(window, @(NSMaxXEdge)) isEqual:@"left"], "without room on its side the drawer opens on the other side");
    Check([RestoredWhileOut(window, NSMaxXEdge, NSDrawerOpenState, NSMaxXEdge, NO) isEqual:@[@"close", @"left"]], "one already out on its side without room there changes sides");
    Check([RestoredWhileOut(window, NSMinXEdge, NSDrawerOpenState, NSMaxXEdge, NO) isEqual:@[@"open"]], "one already out on the only side with room stays");
    [window setFrameOrigin:NSMakePoint(NSMinX(visible) + 20, y)];
    Check([Restored(window, @(NSMinXEdge)) isEqual:@"right"], "and the other way round");
    NSWindow *full = [[FullScreenWindow alloc] initWithContentRect:NSMakeRect(NSMaxX(visible) - 620, y, 600, 500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    Check([Restored(full, @(NSMaxXEdge)) isEqual:@"right"], "in full screen the drawer keeps the side it goes to when the window leaves it");
    TSDrawerOpenRestored(nil);
    puts("PASS: the drawer button shows the side the drawer opens on and follows the window, the drawer and the screens");
} return 0; }
'''
with tempfile.TemporaryDirectory(prefix='texshop-drawer-side-') as directory:
    temp = Path(directory)
    (temp / 'TSDrawerSide.m').write_text(side_source, encoding='utf-8')
    (temp / 'test.m').write_text(program, encoding='utf-8')
    built = subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-w', '-fobjc-arc', '-framework', 'Cocoa',
                            *include_args(root), str(temp / 'test.m'), str(temp / 'TSDrawerSide.m'), '-o', str(temp / 'test')],
                           capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(temp / 'test')], timeout=120, env=environment, capture_output=True, text=True)
    print(result.stdout, end='')
    print(result.stderr, end='', file=sys.stderr)
    if result.returncode == 3:
        broken('no screen to place the windows on')
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit(1)
