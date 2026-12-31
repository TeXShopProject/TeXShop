#!/usr/bin/env python3
"""The divider of the window that shows the source and the Preview side by side.

When the user drags the divider, the share of the window taken by the source is
remembered, once for all documents. A window that opens later puts its divider
there, whichever side the source is on and however wide the window is. Window
resizes and divider moves made by the program are not remembered, and shares
near the edges are kept away from them. A side dragged to the edge folds away,
which is not remembered (run-full-split-fold.py tests the folding itself).

The production TSFullSplitDivider and TSDocument's restoreFullSplitDivider run
unchanged on the windows of the compiled TSDocument nibs of every language,
which are never ordered on screen. The divider is dragged through NSSplitView's
own tracking: a mouse-down on the divider, with the drag and the mouse-up queued
as events for the window.
"""
import argparse, re, subprocess, sys, tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from pathlib import Path
from source_tree import include_args, source_file

MUTATIONS = {
    'not-restored-on-move': ('TSDocument.m',
        '               [fullSplitWindow setFrameFromString:splitPosition];\n            [self restoreFullSplitDivider];\n',
        '               [fullSplitWindow setFrameFromString:splitPosition];\n'),
    'not-restored-with-state': ('TSDocument.m',
        '            [self restoreFullSplitDivider];\n            NSInteger folded',
        '            NSInteger folded'),
    'every-resize': ('TSFullSplitDivider.m',
        '    if (self.restoring || ![TSPreviewSplitDivider isDividerDrag:notification])\n',
        '    if (self.restoring)\n'),
    'left-share': ('TSFullSplitDivider.m',
        '    CGFloat left = source == splitView.subviews.firstObject ? fraction : 1 - fraction;\n',
        '    CGFloat left = fraction;\n'),
    'edges-kept': ('TSFullSplitDivider.m',
        '    CGFloat fraction = MIN(MAX(NSWidth(source.frame) / width, TSFullSplitMinimumFraction), 1 - TSFullSplitMinimumFraction);\n',
        '    CGFloat fraction = NSWidth(source.frame) / width;\n'),
    'width-of-the-nib': ('TSFullSplitDivider.m',
        '    [splitView setPosition:round(left * width) ofDividerAtIndex:0];\n',
        '    [splitView setPosition:round(left * 782) ofDividerAtIndex:0];\n'),
    'garbage-used': ('TSFullSplitDivider.m',
        '    if (!isfinite(fraction) || fraction <= 0 || fraction >= 1)\n        return 0;\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ('TSFullSplitDivider.m', 'TSPreviewSplitDivider.m', 'TSDocument.m')
text = {name: source_file(root, name).read_text(encoding='latin1') for name in names}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    text[name] = replace_counted(text[name], old, new, args.mutation)

document = text['TSDocument.m']
def method(selector):
    start = document.index('\n' + selector) + 1
    return document[start:document.index('\n}\n', start) + 3]

# Opening the combined window, from the start or from separate windows: the
# window gets its frame, then the divider its place, before it is shown.
move = method('- (void) doMove: (id)sender;')
frame = move.index('[fullSplitWindow setFrameFromString:splitPosition];')
place = move.find('[self restoreFullSplitDivider];')
shown = move.index('[self.splitController showWindow: nil];')
restored_on_move = frame < place < shown
# Restoring a combined window when TeXShop starts: after the window's own frame.
state = method('- (void)restoreStateWithCoder:(NSCoder *)coder')
framed = state.find('[(oneWindow ? fullSplitWindow : self.pdfKitWindow) setFrameFromString:')
split_state = state.index('if (fromFullSplitWindow) {')
restored_with_state = 0 < framed < split_state < state.find('[self restoreFullSplitDivider];', split_state)
# The production method, compiled into a stand-in with the same instance variables.
restore_method = method('- (void) restoreFullSplitDivider')

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#import "TSFullSplitDivider.h"
#import "globals.h"
static int failures;
static void Check(BOOL ok, NSString *name) { if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }

// The nib's File's Owner; only the outlets used here are kept.
static NSMutableDictionary *outlets;
@interface TSDocument : NSObject
{
@public
    NSView *leftView, *rightView, *splitView;
}
@property (strong) TSFullSplitDivider *fullSplitDivider;
@end
@interface TSDocument (ActivePartStandIn)
- (void)showActivePart;
@end
@implementation TSDocument (ActivePartStandIn)
// The line along the part with the keyboard is checked in run-active-part-frame.py (#89).
- (void)showActivePart {}
@end
@implementation TSDocument
- (void)setValue:(id)value forUndefinedKey:(NSString *)key { if (value) outlets[key] = value; }
// What the divider calls back; run-full-split-fold.py tests them.
- (void)focusFullSplitSide:(BOOL)source {}
- (void)invalidateRestorableState {}
RESTORE_METHOD
@end
static void Register(NSString *name, Class base) {
    Class c = objc_allocateClassPair(base, name.UTF8String, 0);
    objc_registerClassPair(c);
}

static NSEvent *MouseEvent(NSWindow *window, NSEventType type, NSPoint point) {
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}
// Drags the divider to a position, through NSSplitView's own tracking.
static void DragDivider(NSSplitView *split, CGFloat position) {
    NSWindow *window = split.window;
    CGFloat half = split.dividerThickness / 2, y = NSMidY(split.bounds);
    CGFloat at = [split isSubviewCollapsed:split.subviews[0]] ? 0 : NSMaxX(split.subviews[0].frame);
    NSPoint from = [split convertPoint:NSMakePoint(at + half, y) toView:nil];
    NSPoint to = [split convertPoint:NSMakePoint(position + half, y) toView:nil];
    [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseDragged, to) atStart:NO];
    [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseUp, to) atStart:NO];
    // NSSplitView does not track a divider whose leading side is folded away: the handle over it does.
    NSView *handle = nil;
    for (NSView *view in split.superview.subviews)
        if ([NSStringFromClass(view.class) isEqualToString:@"TSFullSplitEdgeHandle"] && !view.isHidden)
            handle = view;
    // TeXShop sees the press as it passes through -sendEvent:. Here it goes to the view directly.
    ((void (*)(id, SEL, NSPoint, NSWindow *))objc_msgSend)(NSClassFromString(@"TSPreviewSplitDivider"),
                                                         @selector(notePressAt:inWindow:), from, window);
    if (at == 0 && handle != nil)
        [handle mouseDown:MouseEvent(window, NSEventTypeLeftMouseDown, from)];
    else
        [split mouseDown:MouseEvent(window, NSEventTypeLeftMouseDown, from)];
    [window layoutIfNeeded];
    // The event loop back in its default mode ends the drag.
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.05];
    while (until.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
}

static NSData *nibData;
static NSWindow *window;
static NSSplitView *sides;
// A fresh document with the combined window at a width, the source on one side.
static TSDocument *Open(CGFloat width, BOOL sourceOnRight) {
    outlets = [NSMutableDictionary dictionary];
    TSDocument *doc = [TSDocument new];
    NSArray *objects;
    NSNib *nib = [[NSNib alloc] initWithNibData:nibData bundle:nil];
    if (![nib instantiateWithOwner:doc topLevelObjects:&objects]) return nil;
    // The side views and the source's split view arrive in the instance variables.
    sides = (NSSplitView *)doc->leftView.superview;
    window = sides.window;
    // As doMove does: the source goes into one side, the Preview into the other.
    NSView *source = sourceOnRight ? doc->rightView : doc->leftView;
    NSView *preview = sourceOnRight ? doc->leftView : doc->rightView;
    [doc->splitView removeFromSuperview];
    [source addSubview:doc->splitView];
    doc->splitView.frame = source.bounds;
    NSView *pdf = [[NSView alloc] initWithFrame:preview.bounds];
    pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [preview addSubview:pdf];
    [window setFrame:NSMakeRect(40, 40, width, 700) display:NO];
    [window layoutIfNeeded];
    Check(window != nil && fabs(NSWidth(sides.bounds) - width) < 1,
          [NSString stringWithFormat:@"the combined window takes the width %.0f it is given", width]);
    return doc;
}
// Each document's own sides, and the width they share.
static NSSplitView *Sides(TSDocument *doc) { return (NSSplitView *)doc->leftView.superview; }
static CGFloat Shared(TSDocument *doc) { return NSWidth(Sides(doc).bounds) - Sides(doc).dividerThickness; }
static CGFloat SourceShare(TSDocument *doc) {
    NSView *side = [doc->splitView isDescendantOf:doc->leftView] ? doc->leftView : doc->rightView;
    return NSWidth(side.frame) / Shared(doc);
}
static double Remembered(void) { return [NSUserDefaults.standardUserDefaults doubleForKey:FullSplitSourceFractionKey]; }
static BOOL Near(double a, double b) { return fabs(a - b) < 0.006; }

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    Check(RESTORED_ON_MOVE, @"opening the combined window puts the divider in place after the frame and before showing it");
    Check(RESTORED_WITH_STATE, @"a combined window restored at launch puts the divider in place after its frame");
    for (NSString *name in @[@"TSConsoleWindow", @"TSFullSplitWindow", @"TSHTMLWindow", @"TSLogWindow",
                             @"TSPreviewWindow", @"TSTextEditorWindow"]) Register(name, NSWindow.class);
    Register(@"MyPDFView", NSView.class);
    Register(@"MyPDFKitView", PDFView.class); Register(@"ScrapPDFKitView", PDFView.class);
    Register(@"TSTextView", NSTextView.class); Register(@"ScrapTextView", NSTextView.class);
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;

    for (int i = 1; i < argc; i++) {
        NSString *nibName = [NSString stringWithFormat:@" (%s)", argv[i]];
        nibData = [NSData dataWithContentsOfFile:@(argv[i])];
        [defaults removeObjectForKey:FullSplitSourceFractionKey];

        // Nothing remembered yet: the divider stays where the nib has it.
        TSDocument *doc = Open(1400, NO);
        Check(doc != nil && [Sides(doc) isKindOfClass:NSSplitView.class] && Sides(doc).isVertical && Sides(doc).subviews.count == 2,
              [@"the combined window has two sides" stringByAppendingString:nibName]);
        // The other languages have the same window: one remembered share is used there.
        if (i > 1) {
            [defaults setDouble:0.3 forKey:FullSplitSourceFractionKey];
            [doc restoreFullSplitDivider];
            TSDocument *swapped = Open(1000, YES);
            [swapped restoreFullSplitDivider];
            Check(Near(SourceShare(doc), 0.3) && Near(SourceShare(swapped), 0.3),
                  [@"the window opens with the remembered share" stringByAppendingString:nibName]);
            continue;
        }
        CGFloat before = SourceShare(doc);
        [doc restoreFullSplitDivider];
        Check(Near(SourceShare(doc), before) && Remembered() == 0,
              [@"before any drag the divider stays where it was" stringByAppendingString:nibName]);

        // Dragging the divider remembers the source's share.
        DragDivider(Sides(doc), 350);
        Check(Near(SourceShare(doc), 350 / Shared(doc)), [@"the divider was dragged" stringByAppendingString:nibName]);
        double dragged = Remembered();
        Check(Near(dragged, 350 / Shared(doc)), [@"dragging the divider remembers the source's share" stringByAppendingString:nibName]);

        // Window resizes and the program's own moves are not remembered.
        CGFloat wider = NSWidth(Sides(doc).bounds);
        [Sides(doc).window setFrame:NSMakeRect(40, 40, 1100, 700) display:NO];
        [Sides(doc).window layoutIfNeeded];
        Check(wider - NSWidth(Sides(doc).bounds) > 250, [@"the window became narrower" stringByAppendingString:nibName]);
        Check(Remembered() == dragged, [@"resizing the window is not remembered" stringByAppendingString:nibName]);
        Check(fabs(SourceShare(doc) - dragged) < 0.02, [@"resizing the window keeps the share" stringByAppendingString:nibName]);
        [Sides(doc) setPosition:700 ofDividerAtIndex:0];
        Check(Remembered() == dragged, [@"moving the divider from the program is not remembered" stringByAppendingString:nibName]);

        // A new window of another width, for another document, opens with that share.
        TSDocument *other = Open(1000, NO);
        [other restoreFullSplitDivider];
        Check(Near(SourceShare(other), dragged), [@"a new window opens with the remembered share" stringByAppendingString:nibName]);
        // Restoring is not a drag either.
        Check(Remembered() == dragged, [@"opening does not change what is remembered" stringByAppendingString:nibName]);

        // With the source on the right, the source keeps its share.
        TSDocument *swapped = Open(1200, YES);
        [swapped restoreFullSplitDivider];
        Check([swapped->splitView isDescendantOf:swapped->rightView] && Near(SourceShare(swapped), dragged),
              [@"with the source on the right, the source opens with its share" stringByAppendingString:nibName]);
        DragDivider(Sides(swapped), 0.6 * Shared(swapped));
        Check(Near(Remembered(), 0.4), [@"dragging with the source on the right remembers the source's share" stringByAppendingString:nibName]);
        TSDocument *back = Open(1300, NO);
        [back restoreFullSplitDivider];
        Check(Near(SourceShare(back), 0.4), [@"that share is used with the source on the left again" stringByAppendingString:nibName]);

        // A side dragged to the edge folds away, and that is not remembered.
        DragDivider(Sides(back), 0);
        Check([Sides(back) isSubviewCollapsed:Sides(back).subviews[0]], [@"a source dragged to the edge folds away" stringByAppendingString:nibName]);
        Check(Near(Remembered(), 0.4), [@"folding the source away is not remembered" stringByAppendingString:nibName]);
        DragDivider(Sides(back), 0.5 * Shared(back));
        DragDivider(Sides(back), Shared(back));
        Check([Sides(back) isSubviewCollapsed:Sides(back).subviews[1]], [@"a Preview dragged to the edge folds away" stringByAppendingString:nibName]);
        Check(Near(Remembered(), 0.5), [@"folding the Preview away is not remembered" stringByAppendingString:nibName]);
        // In a very wide window a source at its minimum width is remembered at a tenth.
        TSDocument *widest = Open(2400, NO);
        [widest restoreFullSplitDivider];
        DragDivider(Sides(widest), 160);
        Check(Near(SourceShare(widest), 160 / Shared(widest)) && Near(Remembered(), 0.1),
              [@"a narrow source in a very wide window is remembered at a tenth" stringByAppendingString:nibName]);
        // A share near an edge, as stored by an earlier version, opens at a usable width.
        [defaults setDouble:0.97 forKey:FullSplitSourceFractionKey];
        TSDocument *wide = Open(1000, NO);
        [wide restoreFullSplitDivider];
        Check(Near(SourceShare(wide), MIN(0.9, (Shared(wide) - 150) / Shared(wide))),
              [@"the Preview opens at a tenth, and no narrower than its minimum width" stringByAppendingString:nibName]);

        // Values that are not a share are left alone.
        for (id value in @[@0, @-0.3, @1, @4.5, @(NAN), @"wide"]) {
            [defaults setObject:value forKey:FullSplitSourceFractionKey];
            TSDocument *odd = Open(1000, NO);
            CGFloat nib = SourceShare(odd);
            [odd restoreFullSplitDivider];
            Check(Near(SourceShare(odd), nib), [[NSString stringWithFormat:@"a stored %@ leaves the divider alone", value]
                                               stringByAppendingString:nibName]);
        }
        Check([TSFullSplitDivider usableFraction:0.02] == 0.1 && [TSFullSplitDivider usableFraction:0.97] == 0.9 &&
              Near([TSFullSplitDivider usableFraction:0.3], 0.3), @"shares near the edges are kept a tenth away");
    }
    if (failures) return 1;
    printf("PASS: the source's share of the combined window is remembered by dragging and used when it opens on %d windows\n", argc - 1);
} return 0; }
'''
program = (program.replace('RESTORE_METHOD', restore_method)
           .replace('RESTORED_ON_MOVE', 'YES' if restored_on_move else 'NO')
           .replace('RESTORED_WITH_STATE', 'YES' if restored_with_state else 'NO'))

# All the behaviour on the Base window, and the remembered share on every other language's.
nibs = sorted((str(p) for p in (root / 'Resources/Interfaces').glob('*.lproj/TSDocument.nib/keyedobjects*.nib')),
              key=lambda p: '/Base.lproj/' not in p)
if len(nibs) < 12:
    sys.exit(f'FAIL: only {len(nibs)} compiled TSDocument nibs')
with tempfile.TemporaryDirectory(prefix='texshop-full-split-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='latin1')
    for name in ('TSFullSplitDivider.m', 'TSPreviewSplitDivider.m'):
        (tmp / name).write_text(text[name], encoding='latin1')
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', *include_args(root),
                            '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSFullSplitDivider.m'),
                            str(tmp / 'TSPreviewSplitDivider.m'), str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), str(source_file(root, 'globals.m')), '-o', str(tmp / 'probe')],
                           capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    result = subprocess.run([str(tmp / 'probe'), *nibs], capture_output=True, text=True, timeout=300)
    print(result.stdout, end='')
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        print(result.stderr)
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit('FAIL')
