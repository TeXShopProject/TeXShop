#!/usr/bin/env python3
"""Dragging the divider of a split Preview or a split source toward an edge.

A part has a minimum length of 100 points, or 150 points beside the other; in a small
window a third of the window. Dragged on beyond it, the divider goes on half as fast as
the pointer at first and faster towards the edge, but never more than one and a half times
as fast, where the part is gone, without a jump: a hand moving a little near the edge moves
the divider only a little, and the first part under the toolbar keeps the band until it folds.
Let go shorter than half the minimum, the part closes in a moment and folds into the
other part, and the owner is told which part and how long both parts were when the drag
started; let go longer, it opens to the minimum again in a moment. Dragged back before
the button is released, the part opens again. Over parts that show the source, the text
at the top of each part stays through the drag, also when AppKit scrolls it as the drag
ends. In a window
whose content runs under the toolbar, the first of parts one above the other counts only
below the toolbar's band. A double click on the divider does nothing, and the program
still puts the divider where it likes. Only public API: the split view's delegate.

The production TSPreviewSplitDivider runs unchanged on split views in a window that is
never ordered on screen; the divider is dragged through NSSplitView's own tracking.
TSDocument's sourceSplitPartFolded: runs unchanged on two text views over one text:
the source is no longer split, the part that stays keeps the text at its top and its
selection, and the keyboard stays in the source. The Preview window's side is checked in
run-preview-split-position.py; the hookups are checked in the sources here.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from mutation_outcome import require_failed_check
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

MUTATIONS = {
    'no-stretch': ('TSPreviewSplitDivider.m', '    return round(1.5 * length - 0.5 * length * length / minimum);\n', '    return MAX(0, length);\n'),
    'stops-at-the-minimum': ('TSPreviewSplitDivider.m', '    return round(1.5 * length - 0.5 * length * length / minimum);\n', '    return minimum;\n'),
    'jumps-at-the-edge': ('TSPreviewSplitDivider.m', '    return round(1.5 * length - 0.5 * length * length / minimum);\n', '    return round(sqrt(length * minimum));\n'),
    'band-gone-while-dragging': ('TSPreviewSplitDivider.m', '        return start + TSSplitStretchedLength(first, minimum);\n',
                                 '        CGFloat length = TSSplitStretchedLength(first, minimum);\n        return length > 0 ? start + length : (splitView.isVertical ? NSMinX(splitView.bounds) : NSMinY(splitView.bounds));\n'),
    'band-gone-when-closing': ('TSPreviewSplitDivider.m', '    if (isFirst)\n        position = start + length;\n',
                               '    if (isFirst)\n        position = length > 0 ? start + length : (splitView.isVertical ? NSMinX(splitView.bounds) : NSMinY(splitView.bounds));\n'),
    'no-stretch-at-the-end': ('TSPreviewSplitDivider.m', '    if (second < minimum)\n        return start + shared - TSSplitStretchedLength(second, minimum);\n', ''),
    'fold-at-the-minimum': ('TSPreviewSplitDivider.m', '    CGFloat target = length < minimum / 2 ? 0 : minimum;\n', '    CGFloat target = length < minimum ? 0 : minimum;\n'),
    'never-folds': ('TSPreviewSplitDivider.m', '    CGFloat target = length < minimum / 2 ? 0 : minimum;\n', '    CGFloat target = minimum;\n'),
    'stays-where-let-go': ('TSPreviewSplitDivider.m', '    CGFloat target = length < minimum / 2 ? 0 : minimum;\n', '    CGFloat target = length;\n'),
    'settles-on-new-split': ('TSPreviewSplitDivider.m', '    if (self.settling && !self.placingPart)\n        [self stopSettling];\n', ''),
    'at-once': ('TSPreviewSplitDivider.m', '        double t = MIN(1, -start.timeIntervalSinceNow / duration);\n', '        double t = 1;\n'),
    'text-top-not-kept': ('TSPreviewSplitDivider.m', '        [TSPreviewSplitDivider scrollTextView:textView toCharacter:anchor.index offset:anchor.offset];\n    }\n    self.keepingTextTops = NO;\n',
                          '    }\n    self.keepingTextTops = NO;\n'),
    'text-top-kept-late': ('TSPreviewSplitDivider.m', 'NSEventTypeLeftMouseUp)\n        [self keepTextTops];\n', 'NSEventTypeLeftMouseUp)\n        ;\n'),
    'band-counted': ('TSPreviewSplitDivider.m', '    if (part == splitView.subviews.firstObject)\n        length -= TSSplitHiddenTop(splitView);\n', ''),
    'fixed-minimum': ('TSPreviewSplitDivider.m', '    return MAX(0, MIN(minimum, floor(TSSplitSharedLength(splitView) / 3)));\n', '    return minimum;\n'),
    'program-held': ('TSPreviewSplitDivider.m', '        TSPressedSplitView != splitView || !([TSPreviewSplitDivider isDragEvent:event] || release))\n',
                     '        NO)\n'),
    # The press is never over: the last pressure event of a trackpad after letting go is a drag.
    'press-kept': ('TSPreviewSplitDivider.m', '    if (TSPressedSplitView == self.splitView)\n        TSPressedSplitView = nil;\n', ''),
    'pressure-unheld': ('TSPreviewSplitDivider.m', '    return event.type == NSEventTypeLeftMouseDragged || event.type == NSEventTypePressure;\n',
                        '    return event.type == NSEventTypeLeftMouseDragged;\n'),
    'release-unheld': ('TSPreviewSplitDivider.m', '    BOOL release = event.type == NSEventTypeLeftMouseUp && self.dragging;\n', '    BOOL release = NO;\n'),
    'not-told': ('TSPreviewSplitDivider.m', '        folded(isFirst ? splitView.subviews.firstObject : splitView.subviews.lastObject, before);\n', '        ;\n'),
    # The lengths of the parts are taken again at every step of a drag, so the owner is told the
    # lengths of the last step instead of those before the drag.
    'told-every-step': ('TSPreviewSplitDivider.m', '    if (drag && !self.dragging && splitView.subviews.count == 2) {\n',
                        '    if (drag && self.dragging && splitView.subviews.count == 2)\n'
                        '        self.lengthsAtDragStart = @[@(TSSplitPartLength(splitView, splitView.subviews.firstObject)),\n'
                        '                                    @(TSSplitPartLength(splitView, splitView.subviews.lastObject))];\n'
                        '    if (drag && !self.dragging && splitView.subviews.count == 2) {\n'),
    # The owner is told that a drag starts at every step of it.
    'drag-start-every-step': ('TSPreviewSplitDivider.m', '    if (drag && !self.dragging && splitView.subviews.count == 2) {\n',
                              '    if (drag && self.dragging && self.dragStarted)\n        self.dragStarted();\n'
                              '    if (drag && !self.dragging && splitView.subviews.count == 2) {\n'),
    'double-click-folds': ('TSPreviewSplitDivider.m', '- (BOOL)splitView:(NSSplitView *)splitView shouldCollapseSubview:(NSView *)subview forDoubleClickOnDividerAtIndex:(NSInteger)dividerIndex\n{\n    return NO;\n}\n', ''),
    'source-top-lost': ('TSDocument.m', '    [TSPreviewSplitDivider scrollTextView: textView1 toCharacter: topIndex offset: topOffset];\n', ''),
    'source-selection-lost': ('TSDocument.m', '    [textView1 setSelectedRange: selectedRange];\n    [TSPreviewSplitDivider', '    [TSPreviewSplitDivider'),
    'source-stays-split': ('TSDocument.m', '    [scrollView2 removeFromSuperview];\n    windowIsSplit = NO;\n    textView = textView1;\n    [splitView adjustSubviews];\n',
                           '    [splitView adjustSubviews];\n'),
    'source-keyboard-lost': ('TSDocument.m', '    if (hadKeyboard)\n        [[textView1 window] makeFirstResponder: textView1];\n', ''),
    'source-button-stays': ('TSDocument.m', '    [self showActivePart];\n    TSSplitToggleItemsFollowSplit();\n    [self invalidateRestorableState];\n}\n\n- (void)registerForNotifications',
                            '    [self showActivePart];\n    [self invalidateRestorableState];\n}\n\n- (void)registerForNotifications'),
    'source-resplit-even': ('TSDocument.m', '\t\tif (lengths.count == 2 && self.sourceSplitFoldedSideBySide == [splitView isVertical])\n', '\t\tif (NO)\n'),
    'source-lengths-kept': ('TSDocument.m', '\t\tself.sourceSplitLengthsBeforeFold = nil;\n', ''),
    'source-orientation-ignored': ('TSDocument.m', '\t\tif (lengths.count == 2 && self.sourceSplitFoldedSideBySide == [splitView isVertical])\n', '\t\tif (lengths.count == 2)\n'),
    'drag-start-not-told': ('TSPreviewSplitDivider.m', '        if (self.dragStarted)\n            self.dragStarted();\n', ''),
    'source-not-hooked': ('TSDocument.m', '        [weakDocument sourceSplitPartFolded:part lengthsBefore:lengthsBefore];\n', ''),
    'preview-not-hooked': ('TSPreviewWindow.m', '            [weakSelf splitPartFolded:part lengthsBefore:lengthsBefore];\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ('TSPreviewSplitDivider.m', 'TSDocument.m', 'TSPreviewWindow.m')
original = {name: source_file(root, name).read_text(encoding='latin1') for name in names}
text = dict(original)
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    assert text[name].count(old) == 1, args.mutation
    text[name] = text[name].replace(old, new, 1)

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)
        print('FAIL:', message)

# The hookups: the source and the Preview each hand a part dragged away to the code that unsplits.
document = text['TSDocument.m']
check(re.search(r'self\.sourceSplitDivider = \[\[TSPreviewSplitDivider alloc\] initWithSplitView:splitView\];\s*'
                r'self\.sourceSplitDivider\.partFolded = \^\(NSView \*part, NSArray<NSNumber \*> \*lengthsBefore\) \{\s*'
                r'\[weakDocument sourceSplitPartFolded:part lengthsBefore:lengthsBefore\];\s*\};', document),
      'the split source unsplits when a part is dragged away')
window = text['TSPreviewWindow.m']
check(re.search(r'self\.previewSplitDivider\.partFolded = \^\(NSView \*part, NSArray<NSNumber \*> \*lengthsBefore\) \{\s*'
                r'\[weakSelf splitPartFolded:part lengthsBefore:lengthsBefore\];\s*\};', window),
      'the split Preview unsplits when a part is dragged away')
divider_source = re.sub(r'/\*.*?\*/', '', text['TSPreviewSplitDivider.m'], flags=re.S)
check(re.search(r'-\s*\([^)]*\)\s*_[A-Za-z]', divider_source) is None, 'the divider uses no private method names of AppKit')

folded_method = production_method(document, '- (void) sourceSplitPartFolded: (NSView *)part')
split_method = production_method(document, '- (void) splitWindow: sender') + '\n' + production_method(document, '- (void) splitSourceSideBySide: (BOOL)vertical')
fragments = [('complete method: ' + m, original['TSDocument.m'], production_method(original['TSDocument.m'], m))
             for m in ('- (void) sourceSplitPartFolded: (NSView *)part', '- (void) splitWindow: sender', '- (void) splitSourceSideBySide: (BOOL)vertical')]

program = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewSplitDivider.h"
#import "TSDocumentWindowGlass.h"
static int failures, checks;
static void Check(BOOL ok, NSString *name) { checks++; if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }
static int toggleFollows;
static void TSSplitToggleItemsFollowSplit(void) { toggleFollows++; }

@interface FakeStatusBar : NSObject
@property int changes;
@end
@implementation FakeStatusBar
- (void)selectionDidChange { self.changes++; }
@end

// The source of TSDocument, with the instance variables the production method uses.
@interface TSDocument : NSObject
{
@public
    BOOL windowIsSplit, useFullSplitWindow;
    NSScrollView *scrollView, *scrollView2;
    NSTextView *textView1, *textView2, *textView;
    NSSplitView *splitView;
    NSWindow *fullSplitWindow, *textWindow;
}
@property (strong) FakeStatusBar *sourceStatusBar;
@property (strong) NSArray<NSNumber *> *sourceSplitLengthsBeforeFold;
@property BOOL sourceSplitFoldedSideBySide;
@end
@interface TSDocument (ActivePartStandIn)
- (void)showActivePart;
@end
@implementation TSDocument (ActivePartStandIn)
// The line along the part with the keyboard is checked in run-active-part-frame.py (#89).
- (void)showActivePart {}
@end
@implementation TSDocument
- (void)removeCurrentLineColor:(NSTextView *)view {}
- (void)invalidateRestorableState {}
METHOD
SPLITMETHOD
@end

static NSEvent *MouseEvent(NSWindow *window, NSEventType type, NSPoint point, NSInteger clicks) {
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:clicks pressure:1];
}
static void Settle(void) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.05];
    while (until.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
}
// Where the divider is along the split: the length of the first part.
static CGFloat Position(NSSplitView *split) {
    NSView *first = split.subviews.firstObject;
    return split.isVertical ? NSWidth(first.frame) : NSHeight(first.frame);
}
static NSPoint At(NSSplitView *split, CGFloat position) {
    CGFloat half = split.dividerThickness / 2;
    NSPoint p = split.isVertical ? NSMakePoint(position + half, NSMidY(split.bounds)) : NSMakePoint(NSMidX(split.bounds), position + half);
    return [split convertPoint:p toView:nil];
}
// Drags the divider through positions, as the user does, in steps of 10 points, and lets go at the last.
// lastSeen: where the divider is when the button is released.
static CGFloat lastSeen;
static void (^afterRelease)(void);
// Every step of a drag while it is logged: where the pointer is along the split, and where the divider is.
static NSMutableArray<NSArray<NSNumber *> *> *stepLog;
static void LogSteps(NSSplitView *split) {
    [NSNotificationCenter.defaultCenter addObserverForName:NSSplitViewDidResizeSubviewsNotification object:split queue:nil usingBlock:^(NSNotification *note) {
        NSEvent *event = NSApp.currentEvent;
        if (stepLog == nil || event.type != NSEventTypeLeftMouseDragged)
            return;
        NSPoint p = [split convertPoint:event.locationInWindow fromView:nil];
        CGFloat pointer = (split.isVertical ? p.x : p.y) - split.dividerThickness / 2;
        [stepLog addObject:@[@(pointer), @(Position(split))]];
    }];
}
// A trackpad that senses pressure sends a pressure event after each move while the button is held, and
// NSSplitView asks its delegate where the divider goes on each of them too, at the place of the move
// before (seen with a real trackpad). AppKit makes no such event from a program, and does not ask for
// one made to look like it, so here a move marked with this pressure becomes a pressure event on its
// way to the split view, and the delegate is asked as NSSplitView asks it: pressureLog has the place
// asked for, the answer, and where the divider was.
static BOOL withPressure;
static const float TSPressureMark = 0.25;
static __weak NSSplitView *pressureSplit;
static NSMutableArray<NSArray<NSNumber *> *> *pressureLog;
static IMP oldNextEvent;
static NSEventType PressureType(id self, SEL _cmd) { return NSEventTypePressure; }
static NSEvent *NextEvent(NSApplication *app, SEL _cmd, NSEventMask mask, NSDate *until, NSRunLoopMode mode, BOOL dequeue) {
    NSEvent *event = ((NSEvent *(*)(id, SEL, NSEventMask, NSDate *, NSRunLoopMode, BOOL))oldNextEvent)(app, _cmd, mask, until, mode, dequeue);
    NSSplitView *split = pressureSplit;
    if (dequeue && split != nil && event.type == NSEventTypeLeftMouseDragged && fabs(event.pressure - TSPressureMark) < 0.01) {
        static Class pressureClass;
        if (pressureClass == nil) {
            pressureClass = objc_allocateClassPair(object_getClass(event), "TSTestPressureEvent", 0);
            class_addMethod(pressureClass, @selector(type), (IMP)PressureType, "q@:");
            objc_registerClassPair(pressureClass);
        }
        object_setClass(event, pressureClass);
        NSPoint p = [split convertPoint:event.locationInWindow fromView:nil];
        CGFloat proposed = (split.isVertical ? p.x : p.y) - split.dividerThickness / 2;
        CGFloat answer = [split.delegate splitView:split constrainSplitPosition:proposed ofSubviewAt:0];
        [pressureLog addObject:@[@(proposed), @(answer), @(Position(split))]];
    }
    return event;
}
// Where the button is released, when not where the last move went.
static CGFloat releaseAt = NAN;
// After the button is let go, a trackpad that senses pressure sends one more pressure event: it is the
// event of the application while the part closes or opens, and while the program moves the divider.
static void LastPressure(NSSplitView *split) {
    NSWindow *window = split.window;
    pressureSplit = split;
    [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:At(split, Position(split)) modifierFlags:0
                                       timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
                                         context:nil eventNumber:0 clickCount:0 pressure:TSPressureMark] atStart:YES];
    [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES];
    pressureSplit = nil;
}
static BOOL withLastPressure;
static void Drag(NSSplitView *split, NSArray<NSNumber *> *through) {
    NSWindow *window = split.window;
    NSPoint from = At(split, Position(split));
    CGFloat at = Position(split);
    for (NSNumber *target in through) {
        CGFloat to = target.doubleValue;
        NSInteger steps = MAX(1, (NSInteger)ceil(fabs(to - at) / 10));
        for (NSInteger i = 1; i <= steps; i++) {
            NSPoint point = At(split, at + (to - at) * i / steps);
            [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseDragged, point, 0) atStart:NO];
            if (withPressure) {
                pressureSplit = split;
                [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:point modifierFlags:0
                                                   timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
                                                     context:nil eventNumber:0 clickCount:0 pressure:TSPressureMark] atStart:NO];
            }
        }
        at = to;
    }
    [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseUp, At(split, isfinite(releaseAt) ? releaseAt : at), 1) atStart:NO];
    releaseAt = NAN;
    ((void (*)(id, SEL, NSPoint, NSWindow *))objc_msgSend)(NSClassFromString(@"TSPreviewSplitDivider"), @selector(notePressAt:inWindow:), from, window);
    [split mouseDown:MouseEvent(window, NSEventTypeLeftMouseDown, from, 1)];
    lastSeen = Position(split);
    if (withLastPressure)
        LastPressure(split);
    if (afterRelease)
        afterRelease();
    // The part closes or opens in a moment.
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.4];
    while (until.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
    while ([NSApp nextEventMatchingMask:NSEventMaskAny untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES])
        ;
}

// A window that is never shown, with a split view of two parts.
static NSSplitView *MakeSplit(BOOL vertical, NSSize size, BOOL underToolbar) {
    NSWindowStyleMask mask = NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | (underToolbar ? NSWindowStyleMaskFullSizeContentView : 0);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height) styleMask:mask
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
    split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    split.vertical = vertical;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    [window.contentView addSubview:split];
    for (int i = 0; i < 2; i++)
        [split addSubview:[[NSView alloc] initWithFrame:split.bounds]];
    [split adjustSubviews];
    [split setPosition:round((vertical ? size.width : size.height) / 2) ofDividerAtIndex:0];
    [window layoutIfNeeded];
    return split;
}

static NSView *foldedPart;
static NSArray<NSNumber *> *foldedLengths;
static int foldCalls;
// Where the divider is when the owner is told that a part folds.
static CGFloat positionAtFold;
static TSPreviewSplitDivider *Watch(NSSplitView *split) {
    TSPreviewSplitDivider *divider = [[TSPreviewSplitDivider alloc] initWithSplitView:split];
    foldedPart = nil; foldedLengths = nil; foldCalls = 0;
    __weak NSSplitView *weakSplit = split;
    divider.partFolded = ^(NSView *part, NSArray<NSNumber *> *lengths) {
        foldCalls++; foldedPart = part; foldedLengths = lengths; positionAtFold = Position(weakSplit);
    };
    return divider;
}
static BOOL Near(CGFloat a, CGFloat b) { return fabs(a - b) < 1.5; }
// How long a part is with the pointer that far from the edge, beyond the minimum.
static CGFloat Stretched(CGFloat length, CGFloat minimum) { return length >= minimum ? length : length <= 0 ? 0 : round(1.5 * length - 0.5 * length * length / minimum); }

// A text view that, as AppKit does to a text that runs under the toolbar, scrolls its text when the
// drag of the divider ends.
@interface JumpyTextView : NSTextView
@end
@implementation JumpyTextView
- (void)viewDidEndLiveResize
{
    [super viewDidEndLiveResize];
    NSClipView *clip = self.enclosingScrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, MAX(0, NSMinY(clip.bounds) - 75.5))];
    [self.enclosingScrollView reflectScrolledClipView:clip];
}
@end
static NSUInteger TopCharacter(NSTextView *text) {
    NSClipView *clip = text.enclosingScrollView.contentView;
    NSPoint top = [text convertPoint:NSMakePoint(5, NSMinY(clip.bounds) + clip.contentInsets.top + 1) fromView:clip];
    NSUInteger glyph = [text.layoutManager glyphIndexForPoint:NSMakePoint(top.x, top.y - text.textContainerOrigin.y) inTextContainer:text.textContainer];
    return [text.layoutManager characterIndexForGlyphAtIndex:glyph];
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    Method next = class_getInstanceMethod(NSApplication.class, @selector(nextEventMatchingMask:untilDate:inMode:dequeue:));
    oldNextEvent = method_setImplementation(next, (IMP)NextEvent);
    // A move and the pressure event after it stay two events.
    NSEvent.mouseCoalescingEnabled = NO;
    for (NSNumber *vertical in @[@NO, @YES]) {
        BOOL v = vertical.boolValue;
        NSString *kind = v ? @"side by side" : @"top and bottom";
        CGFloat minimum = v ? 150 : 100;
        NSSize size = NSMakeSize(900, 800);
        CGFloat whole = (v ? size.width : size.height);
        // Beyond the minimum length, the divider goes on more slowly; let go longer than half the minimum,
        // the part opens to the minimum again, at both ends.
        NSSplitView *split = MakeSplit(v, size, NO);
        TSPreviewSplitDivider *divider = Watch(split);
        Check([TSPreviewSplitDivider minimumLengthInSplitView:split] == minimum, [kind stringByAppendingString:@": the minimum length"]);
        Drag(split, @[@(minimum * 0.7)]);
        Check(Near(lastSeen, Stretched(minimum * 0.7, minimum)) && lastSeen < minimum - 5,
              [NSString stringWithFormat:@"%@: dragged on beyond the minimum, the first part goes on shrinking more slowly (%.1f)", kind, lastSeen]);
        Check(Near(Position(split), minimum) && foldCalls == 0, [NSString stringWithFormat:@"%@: let go there, it opens to the minimum again (%.1f)", kind, Position(split)]);
        CGFloat end = whole - split.dividerThickness;
        Drag(split, @[@(end - minimum * 0.7)]);
        Check(Near(end - lastSeen, Stretched(minimum * 0.7, minimum)), [NSString stringWithFormat:@"%@: the second part too (%.1f)", kind, end - lastSeen]);
        Check(Near(end - Position(split), minimum) && foldCalls == 0, [NSString stringWithFormat:@"%@: and it opens to the minimum again (%.1f)", kind, end - Position(split)]);
        // On the way to the edge the part shrinks without a jump.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        Drag(split, @[@(minimum * 0.5)]);
        Check(Near(lastSeen, Stretched(minimum * 0.5, minimum)) && lastSeen > minimum / 2 && lastSeen < minimum,
              [NSString stringWithFormat:@"%@: halfway to the edge, the part is between half the minimum and the minimum (%.1f)", kind, lastSeen]);
        // Moved up and down by a few points near the edge, as a hand does, the divider moves with the pointer,
        // at most one and a half times as far, and stays between the pointer and the minimum.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        LogSteps(split);
        stepLog = [NSMutableArray array];
        NSMutableArray<NSNumber *> *jitter = [NSMutableArray arrayWithObject:@(minimum * 0.3)];
        for (NSNumber *at in @[@8, @3, @9, @1, @6, @0, @5, @2, @10, @4, @-6, @7, @2])
            [jitter addObject:at];
        Drag(split, jitter);
        BOOL steady = stepLog.count > 10, between = YES;
        CGFloat worst = 0;
        for (NSUInteger i = 1; i < stepLog.count; i++) {
            CGFloat moved = fabs(stepLog[i][1].doubleValue - stepLog[i - 1][1].doubleValue);
            CGFloat pointerMoved = fabs(stepLog[i][0].doubleValue - stepLog[i - 1][0].doubleValue);
            worst = MAX(worst, moved - 1.5 * pointerMoved);
            if (moved > 1.5 * pointerMoved + 1.5)
                steady = NO;
            CGFloat pointer = stepLog[i][0].doubleValue, at = stepLog[i][1].doubleValue;
            if (pointer < minimum && (at < pointer - 1.5 || at > minimum + 1.5))
                between = NO;
        }
        NSUInteger stepCount = stepLog.count;
        stepLog = nil;
        Check(steady, [NSString stringWithFormat:@"%@: near the edge the divider moves no more than one and a half times the pointer (%lu steps, worst %.1f over)", kind, (unsigned long)stepCount, worst]);
        Check(between, [NSString stringWithFormat:@"%@: and stays between the pointer and the minimum", kind]);
        foldCalls = 0;
        // The same at the other end.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        stepLog = [NSMutableArray array];
        NSMutableArray<NSNumber *> *jitterEnd = [NSMutableArray array];
        for (NSNumber *at in jitter)
            [jitterEnd addObject:@(end - at.doubleValue)];
        Drag(split, jitterEnd);
        BOOL steadyEnd = stepLog.count > 10, betweenEnd = YES;
        CGFloat worstEnd = 0;
        for (NSUInteger i = 1; i < stepLog.count; i++) {
            CGFloat moved = fabs(stepLog[i][1].doubleValue - stepLog[i - 1][1].doubleValue);
            CGFloat pointerMoved = fabs(stepLog[i][0].doubleValue - stepLog[i - 1][0].doubleValue);
            worstEnd = MAX(worstEnd, moved - 1.5 * pointerMoved);
            if (moved > 1.5 * pointerMoved + 1.5)
                steadyEnd = NO;
            CGFloat pointer = end - stepLog[i][0].doubleValue, at = end - stepLog[i][1].doubleValue;
            if (pointer < minimum && (at < pointer - 1.5 || at > minimum + 1.5))
                betweenEnd = NO;
        }
        NSUInteger stepCountEnd = stepLog.count;
        stepLog = nil;
        Check(steadyEnd, [NSString stringWithFormat:@"%@: at the other end too, the divider moves no more than one and a half times the pointer (%lu steps, worst %.1f over)", kind, (unsigned long)stepCountEnd, worstEnd]);
        Check(betweenEnd, [NSString stringWithFormat:@"%@: and stays between the pointer and the minimum", kind]);
        foldCalls = 0;
        // On a trackpad that senses pressure, a pressure event comes after each move, and NSSplitView asks
        // where the divider goes on it too: it stays where the move put it, not where the pointer is.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        pressureLog = [NSMutableArray array];
        withPressure = YES;
        Drag(split, jitter);
        withPressure = NO;
        BOOL stays = pressureLog.count > 10;
        CGFloat farthest = 0;
        for (NSArray<NSNumber *> *step in pressureLog) {
            farthest = MAX(farthest, fabs(step[1].doubleValue - step[2].doubleValue));
            if (fabs(step[1].doubleValue - step[2].doubleValue) > 1)
                stays = NO;
        }
        Check(stays, [NSString stringWithFormat:@"%@: with a pressure event after each move, the divider does not jump to the pointer (%lu events, farthest %.1f)", kind, (unsigned long)pressureLog.count, farthest]);
        pressureLog = nil;
        foldCalls = 0;
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        pressureLog = [NSMutableArray array];
        withPressure = YES;
        Drag(split, jitterEnd);
        withPressure = NO;
        BOOL staysEnd = pressureLog.count > 10;
        CGFloat farthestEnd = 0;
        for (NSArray<NSNumber *> *step in pressureLog) {
            farthestEnd = MAX(farthestEnd, fabs(step[1].doubleValue - step[2].doubleValue));
            if (fabs(step[1].doubleValue - step[2].doubleValue) > 1)
                staysEnd = NO;
        }
        Check(staysEnd, [NSString stringWithFormat:@"%@: at the other end too (%lu events, farthest %.1f)", kind, (unsigned long)pressureLog.count, farthestEnd]);
        pressureLog = nil;
        foldCalls = 0;
        // Let go away from where the last move went, the divider is placed the same way, and the part
        // opens or folds by where the divider is, not where the pointer is.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        releaseAt = minimum * 0.4;
        Drag(split, @[@(minimum * 0.6)]);
        Check(Near(lastSeen, Stretched(minimum * 0.4, minimum)) && lastSeen > minimum / 2,
              [NSString stringWithFormat:@"%@: let go beside the last move, the divider is where the drag puts it (%.1f)", kind, lastSeen]);
        Check(Near(Position(split), minimum) && foldCalls == 0, [NSString stringWithFormat:@"%@: and the part opens to the minimum again (%.1f)", kind, Position(split)]);
        foldCalls = 0;
        // Let go shorter than half the minimum, the part closes and folds into the other.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        CGFloat before1 = Position(split), before2 = end - before1;
        Drag(split, @[@(minimum * 0.2)]);
        Check(Near(lastSeen, Stretched(minimum * 0.2, minimum)) && lastSeen > 1, [NSString stringWithFormat:@"%@: near the edge the part is still there (%.1f)", kind, lastSeen]);
        Check(foldCalls == 1 && foldedPart == split.subviews.firstObject && Near(Position(split), 0),
              [NSString stringWithFormat:@"%@: let go, the first part closes and folds into the other (%.1f)", kind, Position(split)]);
        Check(foldedLengths.count == 2 && Near(foldedLengths[0].doubleValue, before1) && Near(foldedLengths[1].doubleValue, before2),
              [NSString stringWithFormat:@"%@: with the lengths before the drag (%@)", kind, foldedLengths]);
        // With the last pressure event of a trackpad after the button is let go, the part closing is not a
        // new drag: the lengths are still those before the drag, and split again, the parts are as before.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
        withLastPressure = YES;
        Drag(split, @[@(minimum * 0.2)]);
        withLastPressure = NO;
        Check(foldCalls == 1 && foldedLengths.count == 2 && Near(foldedLengths[0].doubleValue, before1) && Near(foldedLengths[1].doubleValue, before2),
              [NSString stringWithFormat:@"%@: with the last pressure event after letting go, still the lengths before the drag (%@)", kind, [foldedLengths componentsJoinedByString:@", "]]);
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
        withLastPressure = YES;
        Drag(split, @[@(end - minimum * 0.2)]);
        withLastPressure = NO;
        Check(foldCalls == 1 && foldedLengths.count == 2 && Near(foldedLengths[0].doubleValue, before1) && Near(foldedLengths[1].doubleValue, before2),
              [NSString stringWithFormat:@"%@: at the other end too (%@)", kind, [foldedLengths componentsJoinedByString:@", "]]);
        // After a drag, with that event still the event of the application, the program moves the divider
        // near the edge: that is not a drag, and the part neither closes nor folds.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
        withLastPressure = YES;
        Drag(split, @[@250]);
        withLastPressure = NO;
        LastPressure(split);
        [split setPosition:round(minimum * 0.2) ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        Settle(); Settle(); Settle(); Settle(); Settle(); Settle();
        Check(foldCalls == 0 && Near(Position(split), round(minimum * 0.2)),
              [NSString stringWithFormat:@"%@: after the drag, the program moves the divider with the last pressure event, and nothing folds (%.1f)", kind, Position(split)]);
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
        Drag(split, @[@(-20)]);
        Check(Near(lastSeen, 0) && foldCalls == 1, [NSString stringWithFormat:@"%@: at the edge the part is gone, and folds (%.1f)", kind, lastSeen]);
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
        Drag(split, @[@(end - minimum * 0.2)]);
        Check(foldCalls == 1 && foldedPart == split.subviews.lastObject && Near(Position(split), end),
              [NSString stringWithFormat:@"%@: the second part folds into the first (%.1f)", kind, Position(split)]);
        // It closes and opens in a moment, not at once.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
        __block CGFloat soon = -1;
        afterRelease = ^{
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.05];
            while (until.timeIntervalSinceNow > 0)
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
            soon = Position(split);
        };
        Drag(split, @[@(minimum * 0.7)]);
        afterRelease = nil;
        Check(soon > lastSeen + 0.5 && soon < minimum - 0.5 && Near(Position(split), minimum),
              [NSString stringWithFormat:@"%@: it opens to the minimum in a moment (%.1f, %.1f, %.1f)", kind, lastSeen, soon, Position(split)]);
        // Unsplit and split again while a part closes or opens: the new split stays as it is made.
        for (NSNumber *pointer in @[@(minimum * 0.2), @(minimum * 0.7)]) {
            [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
            afterRelease = ^{
                // While the part closes or opens.
                NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.05];
                while (until.timeIntervalSinceNow > 0)
                    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
                NSView *second = split.subviews.lastObject;
                [second removeFromSuperview];
                [split adjustSubviews];
                [split addSubview:second];
                [split adjustSubviews];
                [split setPosition:350 ofDividerAtIndex:0];
                [split.window layoutIfNeeded];
            };
            Drag(split, @[pointer]);
            afterRelease = nil;
            Check(foldCalls == 0 && split.subviews.count == 2 && Near(Position(split), 350),
                  [NSString stringWithFormat:@"%@: split again while a part %@, the new split stays (%.1f, %d)", kind,
                   pointer.doubleValue < minimum * 0.5 ? @"closes" : @"opens", Position(split), foldCalls]);
        }
        // The owner hears once when the drag starts, before anything moved.
        __block int starts = 0; __block CGFloat startPosition = -1;
        divider.dragStarted = ^{ starts++; startPosition = Position(split); };
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        Drag(split, @[@200, @250]);
        Check(starts == 1 && Near(startPosition, 300), [NSString stringWithFormat:@"%@: told once when the drag starts (%d, %.1f)", kind, starts, startPosition]);
        divider.dragStarted = nil;
        // Dragged back before letting go: the part opens again, nothing folds.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; foldCalls = 0;
        Drag(split, @[@(minimum * 0.2), @250]);
        Check(Near(Position(split), 250) && foldCalls == 0, [NSString stringWithFormat:@"%@: dragged back, the part opens again (%.1f)", kind, Position(split)]);
        // Let go just longer than half the minimum, it opens to the minimum again.
        Drag(split, @[@(minimum * 0.45)]);
        Check(lastSeen >= minimum / 2 && Near(Position(split), minimum) && foldCalls == 0,
              [NSString stringWithFormat:@"%@: just past half, it opens to the minimum (%.1f)", kind, lastSeen]);
        // The program puts the divider anywhere.
        [split setPosition:20 ofDividerAtIndex:0]; [split.window layoutIfNeeded]; Settle();
        Check(Near(Position(split), 20) && foldCalls == 0, [kind stringByAppendingString:@": the program still places the divider freely"]);
        // A double click on the divider does nothing.
        [split setPosition:300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        id<NSSplitViewDelegate> delegate = split.delegate;
        Check(delegate == (id)divider && [delegate respondsToSelector:@selector(splitView:shouldCollapseSubview:forDoubleClickOnDividerAtIndex:)] &&
              ![delegate splitView:split shouldCollapseSubview:split.subviews.firstObject forDoubleClickOnDividerAtIndex:0],
              [kind stringByAppendingString:@": a double click folds nothing"]);
        // In a small window, a part can go down to a third of it.
        NSSplitView *small = MakeSplit(v, NSMakeSize(v ? 300 : 900, v ? 800 : 240), NO);
        TSPreviewSplitDivider *smallDivider = Watch(small);
        CGFloat third = floor(((v ? 300 : 240) - small.dividerThickness) / 3);
        Check(Near([TSPreviewSplitDivider minimumLengthInSplitView:small], third), [kind stringByAppendingString:@": a small window takes a third"]);
        Drag(small, @[@(third * 0.7)]);
        Check(Near(Position(small), third) && foldCalls == 0, [NSString stringWithFormat:@"%@: a small window opens to a third (%.1f)", kind, Position(small)]);
        (void)smallDivider;
        // Without partFolded, the divider moves as before.
        NSSplitView *plain = MakeSplit(v, size, NO);
        TSPreviewSplitDivider *plainDivider = [[TSPreviewSplitDivider alloc] initWithSplitView:plain];
        Drag(plain, @[@40]);
        Check(Near(Position(plain), 40), [NSString stringWithFormat:@"%@: without anyone to tell, the divider goes anywhere (%.1f)", kind, Position(plain)]);
        (void)plainDivider;
        [split.window close]; [small.window close]; [plain.window close];
    }
    {   // Under the toolbar's band, the first of parts one above the other counts only below it.
        NSSplitView *split = MakeSplit(NO, NSMakeSize(800, 800), YES);
        CGFloat band = MAX(0, split.safeAreaInsets.top);
        Check(band > 10, [NSString stringWithFormat:@"under the toolbar: there is a band (%.1f)", band]);
        TSPreviewSplitDivider *bandDivider = Watch(split);
        [split setPosition:band + 300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        Drag(split, @[@(band + 70)]);
        Check(Near(lastSeen, band + Stretched(70, 100)) && Near(Position(split), band + 100) && foldCalls == 0,
              [NSString stringWithFormat:@"under the toolbar: the first part opens to 100 points below the band (%.1f, %.1f)", lastSeen - band, Position(split) - band]);
        // Dragged on into the band and back, the first part keeps the band until it folds: the second part
        // does not run under the toolbar and back.
        [split setPosition:band + 300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        LogSteps(split);
        stepLog = [NSMutableArray array];
        Drag(split, @[@(band + 20), @(band - 30), @(band + 5), @(band - 10), @(band + 8), @(band - 20)]);
        CGFloat lowest = CGFLOAT_MAX;
        for (NSArray<NSNumber *> *step in stepLog)
            lowest = MIN(lowest, step[1].doubleValue);
        Check(stepLog.count > 5 && Near(lowest, band), [NSString stringWithFormat:@"under the toolbar: dragged into the band, the divider stays below it (%.1f)", lowest - band]);
        Check(foldCalls == 1, [NSString stringWithFormat:@"under the toolbar: let go there, it folds (%d)", foldCalls]);
        stepLog = nil; foldCalls = 0;
        // The same with a pressure event after each move.
        [split setPosition:band + 300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        pressureLog = [NSMutableArray array];
        withPressure = YES;
        Drag(split, @[@(band + 20), @(band - 30), @(band + 5), @(band - 10), @(band + 8), @(band - 20)]);
        withPressure = NO;
        CGFloat lowestAnswer = CGFLOAT_MAX;
        for (NSArray<NSNumber *> *step in pressureLog)
            lowestAnswer = MIN(lowestAnswer, step[1].doubleValue);
        Check(pressureLog.count > 5 && Near(lowestAnswer, band), [NSString stringWithFormat:@"under the toolbar: with pressure events too, the divider stays below the band (%.1f)", lowestAnswer - band]);
        pressureLog = nil; foldCalls = 0;
        [split setPosition:band + 300 ofDividerAtIndex:0]; [split.window layoutIfNeeded];
        positionAtFold = -1;
        Drag(split, @[@(band + 10)]);
        Check(foldCalls == 1 && Near(foldedLengths[0].doubleValue, 300), [NSString stringWithFormat:@"under the toolbar: it folds, its length counted below the band (%@)", foldedLengths]);
        Check(Near(positionAtFold, band), [NSString stringWithFormat:@"under the toolbar: the part closes to just below the band, not under the toolbar, before it folds (%.1f, band %.1f)", positionAtFold, band]);
        (void)bandDivider;
        [split.window close];
    }
    {   // Over parts that show the source, the text at the top of each stays through the drag, also when
        // AppKit scrolls it as the drag ends.
        NSSplitView *split = MakeSplit(NO, NSMakeSize(600, 700), NO);
        for (NSView *part in [split.subviews copy]) [part removeFromSuperview];
        NSTextStorage *storage = [NSTextStorage new];
        NSMutableString *string = [NSMutableString string];
        for (int i = 0; i < 400; i++) [string appendFormat:@"Line %d of the source.\n", i];
        [storage replaceCharactersInRange:NSMakeRange(0, 0) withString:string];
        NSMutableArray<NSTextView *> *texts = [NSMutableArray array];
        for (int i = 0; i < 2; i++) {
            NSScrollView *scroll = [JumpyTextView scrollableTextView];
            scroll.frame = split.bounds;
            NSTextView *text = scroll.documentView;
            [text.layoutManager replaceTextStorage:storage];
            [split addSubview:scroll];
            [texts addObject:text];
        }
        [split adjustSubviews];
        [split setPosition:350 ofDividerAtIndex:0];
        [split.window layoutIfNeeded];
        TSPreviewSplitDivider *textDivider = Watch(split);
        [texts[0] scrollPoint:NSMakePoint(0, 1500)];
        [texts[1] scrollPoint:NSMakePoint(0, 3000)];
        NSUInteger top0 = TopCharacter(texts[0]), top1 = TopCharacter(texts[1]);
        __block NSUInteger atRelease0 = 0, atRelease1 = 0;
        afterRelease = ^{ atRelease0 = TopCharacter(texts[0]); atRelease1 = TopCharacter(texts[1]); };
        Drag(split, @[@200, @500, @280]);
        afterRelease = nil;
        Check(atRelease0 == top0 && atRelease1 == top1, [NSString stringWithFormat:@"source: when the drag ends, the text at the top of each part is still there (%lu/%lu, %lu/%lu)",
              (unsigned long)atRelease0, (unsigned long)top0, (unsigned long)atRelease1, (unsigned long)top1]);
        Check(TopCharacter(texts[0]) == top0 && TopCharacter(texts[1]) == top1, @"source: after the drag too");
        // Folded, the part that is left keeps its text at the top.
        [texts[0] scrollPoint:NSMakePoint(0, 1500)];
        top0 = TopCharacter(texts[0]);
        __block NSUInteger stillTop = 0;
        textDivider.partFolded = ^(NSView *part, NSArray<NSNumber *> *lengths) { foldCalls++; stillTop = TopCharacter(texts[0]); };
        foldCalls = 0;
        Drag(split, @[@(700 - 10)]);
        Check(foldCalls == 1 && stillTop == top0, [NSString stringWithFormat:@"source: the part that is left has the same text at its top when the other folds (%lu, %lu)",
              (unsigned long)stillTop, (unsigned long)top0]);
        [split.window close];
    }
    {   // The split source: the part that stays keeps the text at its top and its selection.
        for (NSNumber *firstGoes in @[@NO, @YES]) {
            NSString *kind = firstGoes.boolValue ? @"source, top part dragged away" : @"source, bottom part dragged away";
            TSDocument *doc = [TSDocument new];
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 700) styleMask:NSWindowStyleMaskTitled
                                                             backing:NSBackingStoreBuffered defer:NO];
            window.releasedWhenClosed = NO;
            NSSplitView *split = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
            [window.contentView addSubview:split];
            NSTextStorage *storage = [NSTextStorage new];
            NSMutableString *string = [NSMutableString string];
            for (int i = 0; i < 400; i++) [string appendFormat:@"Line %d of the source.\n", i];
            [storage replaceCharactersInRange:NSMakeRange(0, 0) withString:string];
            NSScrollView *scrolls[2]; NSTextView *texts[2];
            for (int i = 0; i < 2; i++) {
                // As the source's text views: scrolling text views over one text.
                NSScrollView *scroll = [NSTextView scrollableTextView];
                scroll.frame = split.bounds;
                NSTextView *text = scroll.documentView;
                [text.layoutManager replaceTextStorage:storage];
                [split addSubview:scroll];
                scrolls[i] = scroll; texts[i] = text;
            }
            [split adjustSubviews];
            [split setPosition:300 ofDividerAtIndex:0];
            [window layoutIfNeeded];
            doc->scrollView = scrolls[0]; doc->scrollView2 = scrolls[1];
            doc->textView1 = texts[0]; doc->textView2 = texts[1]; doc->textView = texts[0];
            doc->splitView = split; doc->windowIsSplit = YES;
            doc.sourceStatusBar = [FakeStatusBar new];
            NSTextView *kept = firstGoes.boolValue ? texts[1] : texts[0];
            [kept scrollPoint:NSMakePoint(0, 1234)];
            [kept setSelectedRange:NSMakeRange(2000, 7)];
            [window makeFirstResponder:firstGoes.boolValue ? texts[0] : texts[1]];
            // The text at the top of the part that stays, where it is in the window.
            NSUInteger glyph = [kept.layoutManager glyphIndexForPoint:NSMakePoint(5, NSMinY(kept.visibleRect) - kept.textContainerOrigin.y + 1)
                                                      inTextContainer:kept.textContainer];
            NSUInteger topChar = [kept.layoutManager characterIndexForGlyphAtIndex:glyph];
            // The drag left the other part without height.
            [split setPosition:firstGoes.boolValue ? 0 : NSHeight(split.bounds) ofDividerAtIndex:0];
            [window layoutIfNeeded];
            int toggles = toggleFollows;
            [doc sourceSplitPartFolded:firstGoes.boolValue ? scrolls[0] : scrolls[1] lengthsBefore:@[@200, @491]];
            [window layoutIfNeeded];
            Check(!doc->windowIsSplit && scrolls[1].superview == nil && doc->textView == texts[0] && split.subviews.count == 1,
                  [kind stringByAppendingString:@": the source is no longer split"]);
            Check(Near(NSHeight(scrolls[0].frame), NSHeight(split.bounds)), [kind stringByAppendingString:@": the part that stays fills the source"]);
            NSUInteger glyph1 = [texts[0].layoutManager glyphIndexForPoint:NSMakePoint(5, NSMinY(texts[0].visibleRect) - texts[0].textContainerOrigin.y + 1)
                                                          inTextContainer:texts[0].textContainer];
            NSUInteger top1 = [texts[0].layoutManager characterIndexForGlyphAtIndex:glyph1];
            Check(top1 == topChar, [NSString stringWithFormat:@"%@: the text at its top stays (%lu, %lu)", kind, (unsigned long)top1, (unsigned long)topChar]);
            Check(NSEqualRanges(texts[0].selectedRange, NSMakeRange(2000, 7)), [kind stringByAppendingString:@": its selection stays"]);
            Check(window.firstResponder == texts[0], [kind stringByAppendingString:@": the keyboard stays in the source"]);
            Check(toggleFollows == toggles + 1 && doc.sourceStatusBar.changes == 1, [kind stringByAppendingString:@": the split button and the status bar follow"]);
            // Not split, or not a part: nothing happens.
            [doc sourceSplitPartFolded:scrolls[1] lengthsBefore:@[@1, @1]];
            Check(toggleFollows == toggles + 1, [kind stringByAppendingString:@": an unsplit source stays as it is"]);
            // Split again (Window > Split Window): the parts come back as they were before the drag.
            doc->textWindow = window;
            [doc splitWindow:nil];
            [window layoutIfNeeded];
            CGFloat top = NSHeight(scrolls[0].frame), bottom = NSHeight(scrolls[1].frame);
            Check(doc->windowIsSplit && fabs(top / (top + bottom) - 200.0 / 691) < 0.01,
                  [NSString stringWithFormat:@"%@: split again, the parts are as before the drag (%.1f, %.1f)", kind, top, bottom]);
            Check(doc.sourceSplitLengthsBeforeFold == nil, [kind stringByAppendingString:@": only the next split"]);
            [doc splitWindow:nil];
            [doc splitWindow:nil];
            [window layoutIfNeeded];
            Check(fabs(NSHeight(scrolls[0].frame) - NSHeight(scrolls[1].frame)) <= 1, [kind stringByAppendingString:@": later splits are even, as before"]);
            // Folded side by side, a split one above the other is even.
            [split setVertical:YES]; [split adjustSubviews];
            [doc sourceSplitPartFolded:scrolls[1] lengthsBefore:@[@100, @400]];
            [doc splitWindow:nil];
            [window layoutIfNeeded];
            Check(fabs(NSHeight(scrolls[0].frame) - NSHeight(scrolls[1].frame)) <= 1, [kind stringByAppendingString:@": parts that were side by side do not size parts one above the other"]);
            [window close];
        }
    }
    if (failures) return 1;
    printf("PASS: %d checks\n", checks);
    return 0;
}}
'''
program = program.replace('SPLITMETHOD', split_method).replace('METHOD', folded_method)
if not args.mutation:
    verify_embedded(program, fragments)

with tempfile.TemporaryDirectory(prefix='texshop-split-part-fold-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='latin1')
    (tmp / 'TSPreviewSplitDivider.m').write_text(text['TSPreviewSplitDivider.m'], encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', *include_args(root),
                    '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSPreviewSplitDivider.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root / 'Sources/Windows/TSDocumentWindowGlass.m'),
                    '-o', str(tmp / 'probe')], check=True)
    home = tmp / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=300,
                            env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'})
    print(result.stdout, end='')
    if args.mutation and require_failed_check(args.mutation, result) or not args.mutation and result.returncode:
        print(result.stderr[-2000:], end='')
        failures.append('probe')

if args.mutation:
    if not failures:
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif failures:
    sys.exit('FAIL')
