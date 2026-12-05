#!/usr/bin/env python3
"""Dragging the divider of a Preview window split into a top and a bottom part,
and changing the height of such a window.

The parts also follow the size of the window when a view in the window uses Auto
Layout, as the line along the active part does (#47): NSSplitView then leaves their
sizes to the keeper. So does the part that remains when the window is unsplit, and Fit to
Window follows the size of the window there (#50).

Each part keeps the text at its top edge: when the divider is dragged, the top part
shows more or less below it and the text of the bottom part moves with the divider;
when the window gets taller or shorter, both parts keep their tops. Moves of the
divider by the program, an unsplit window and a window split side by side are left
alone.

During a drag, PDFKit must not scroll the parts away at any step only for them to be
put back, and a part pushed to no height must come back with its text. How far the
text moves is measured at every step of the drag.

The production TSPreviewSplitDivider runs unchanged with two real PDFViews, set up as
in TSDocument.nib, in an NSSplitView in a window that is never ordered on screen. The
divider is dragged through NSSplitView's own tracking: a mouse-down on the divider,
with the drags and the mouse-up queued as events for the window.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from mutation_outcome import broken, replace_counted, require_failed_check
from source_tree import include_args, source_file

MUTATIONS = {
    'no-scroll': ('TSPreviewSplitDivider.m', '            [clip scrollToPoint:target];\n', ''),
    # A drag anywhere in the window counts, as for a resize the program makes during another drag.
    # A press on a part counts for the split view the part is in.
    'press-in-part-counts': ('TSPreviewSplitDivider.m',
        '    TSPressedSplitView = [hit isKindOfClass:[NSSplitView class]] ? (NSSplitView *)hit : nil;\n',
        '    while (hit != nil && ![hit isKindOfClass:[NSSplitView class]])\n        hit = hit.superview;\n    TSPressedSplitView = (NSSplitView *)hit;\n'),
    'title-bar-counts': ('TSPreviewSplitDivider.m', '        if (inSafeArea)\n', '        if (YES)\n'),
    'top-line-left-out': ('TSPreviewSplitDivider.m',
        'inContent.y >= NSMinY(safe) && inContent.y <= NSMaxY(safe);', 'inContent.y >= NSMinY(safe) && inContent.y < NSMaxY(safe);'),
    'unknown-window-keeps-press': ('TSPreviewSplitDivider.m',
        '    [self notePressAt:event.locationInWindow inWindow:window];\n',
        '    if (window != nil)\n        [self notePressAt:event.locationInWindow inWindow:window];\n'),
    'any-press-counts': ('TSPreviewSplitDivider.m',
        '    return TSPressedSplitView == splitView;\n', '    return YES;\n'),
    'no-drag-needed': ('TSPreviewSplitDivider.m',
        '        ![TSPreviewSplitDivider isDragEvent:NSApp.currentEvent])\n', '        NO)\n'),
    'every-resize': ('TSPreviewSplitDivider.m',
        '+ (BOOL)isDividerDrag:(NSNotification *)notification\n{\n', '+ (BOOL)isDividerDrag:(NSNotification *)notification\n{\n    return YES;\n'),
    'not-installed': ('TSPreviewWindow.m',
        '        self.previewSplitDivider = [[TSPreviewSplitDivider alloc] initWithSplitView:self.pdfKitSplitView];\n', ''),
    # PDFKit is told about every step of a drag, and scrolls the parts away each time.
    'pdfkit-every-step': ('TSPreviewSplitDivider.m',
        '            view.postsFrameChangedNotifications = NO;\n            anchor.quiet = YES;\n', ''),
    # A part pushed to no height loses its place.
    'empty-part-forgotten': ('TSPreviewSplitDivider.m',
        '        (empty || TSPartStillAt(clip, anchor.origin)))', '        !empty && TSPartStillAt(clip, anchor.origin))'),
    # PDFKit is never told about the size after a drag.
    'never-finished': ('TSPreviewSplitDivider.m',
        '        view.postsFrameChangedNotifications = YES;\n        if (view.superview', '        if (view.superview'),
    # The top edge counts the content insets, which change for a moment during a window resize.
    'inset-edge': ('TSPreviewSplitDivider.m',
        '    return clip.isFlipped ? NSMinY(clip.bounds) : NSMaxY(clip.bounds);\n',
        '    NSEdgeInsets insets = ((NSScrollView *)clip.superview).contentInsets;\n'
        '    return clip.isFlipped ? NSMinY(clip.bounds) + insets.top : NSMaxY(clip.bounds) - insets.top;\n'),
    # Any move of the scroll position, also an alignment to the pixels, reads the text at the top again.
    'exact-origin': ('TSPreviewSplitDivider.m', '        (empty || TSPartStillAt(clip, anchor.origin)))', '        (empty || NSEqualPoints(clip.bounds.origin, anchor.origin)))'),
    # Window resizes are not seen.
    'no-window-resize': ('TSPreviewSplitDivider.m',
        '        if (splitView.delegate == nil)\n            splitView.delegate = self;\n', ''),
    # The sizing is handed back to NSSplitView, which leaves the parts as they were under Auto Layout (#47).
    'sizing-handed-back': ('TSPreviewSplitDivider.m',
        '    if (TSSplitViewPartsFill(splitView, parts))\n        return;\n', '    return;\n'),
    # The parts of a top and bottom split keep their width (#47).
    'width-kept': ('TSPreviewSplitDivider.m', ': NSMakeRect(NSMinX(bounds), position, NSWidth(bounds), length);', ': NSMakeRect(NSMinX(bounds), position, NSWidth(part.frame), length);'),
    # The parts keep their length along the split, and the last one takes all of the change.
    'last-takes-all': ('TSPreviewSplitDivider.m',
        '            length = round((vertical ? NSWidth(part.frame) : NSHeight(part.frame)) * newTotal / oldTotal);\n',
        '            length = vertical ? NSWidth(part.frame) : NSHeight(part.frame);\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--binary', type=Path, help='write the test program, built for macOS 14 and later, here instead of running it')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
text = {name: source_file(root, name).read_text(encoding='latin1') for name in ('TSPreviewSplitDivider.m', 'TSPreviewWindow.m')}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    text[name] = replace_counted(text[name], old, new, args.mutation)

# The Preview window installs the divider keeper whenever it splits or unsplits.
window = text['TSPreviewWindow.m']
start = window.rindex('- (void) mainSplitPdfKitWindow\n{\n    NSSize')  # the earlier one is commented out
body = window[start:window.index('\n}\n', start)]
installed = ('self.previewSplitDivider = [[TSPreviewSplitDivider alloc] initWithSplitView:self.pdfKitSplitView];' in body
             and '#import "TSPreviewSplitDivider.h"' in window)

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewSplitDivider.h"
static int failures;
static void Check(BOOL ok, NSString *name) { if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }

static PDFDocument *MakeDocument(void) {
    PDFDocument *document = [PDFDocument new];
    for (int i = 0; i < 8; i++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
        [image lockFocus]; [NSColor.whiteColor set]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [image unlockFocus];
        [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    }
    return document;
}
static NSEvent *MouseEvent(NSWindow *window, NSEventType type, NSPoint point) {
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}
// The event loop back in the default mode, as after a drag or a live resize.
static void RunLoop(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]]; }

// The text at the top edge of a part, kept as a point on a page.
typedef struct { PDFPage *page; NSPoint point; } Mark;
static NSClipView *Clip(PDFView *view) { return view.documentView.enclosingScrollView.contentView; }
static Mark TopMark(PDFView *view) {
    NSClipView *clip = Clip(view); NSRect b = clip.bounds;
    NSPoint top = [view convertPoint:NSMakePoint(NSMidX(b), clip.isFlipped ? NSMinY(b) : NSMaxY(b)) fromView:clip];
    PDFPage *page = [view pageForPoint:top nearest:YES];
    return (Mark){page, [view convertPoint:top toPage:page]};
}
// How far the marked text is from the top edge of the part, in points in the window.
static CGFloat Off(PDFView *view, Mark mark) {
    NSClipView *clip = Clip(view); NSRect b = clip.bounds;
    if (NSIsEmptyRect(b)) return 0;
    NSPoint edge = [clip convertPoint:NSMakePoint(NSMidX(b), clip.isFlipped ? NSMinY(b) : NSMaxY(b)) toView:nil];
    return [view convertPoint:[view convertPoint:mark.point fromPage:mark.page] toView:nil].y - edge.y;
}

// Both parts are scrolled into the middle of a page, away from where they are.
static void ScrollParts(PDFView *upper, PDFView *lower) {
    for (PDFView *view in @[upper, lower]) {
        NSClipView *clip = Clip(view);
        NSRect page = [view.documentView convertRect:[view convertRect:[[view.document pageAtIndex:view == upper ? 1 : 4]
            boundsForBox:kPDFDisplayBoxCropBox] fromPage:[view.document pageAtIndex:view == upper ? 1 : 4]] fromView:view];
        // A point a little more than half way down the page.
        CGFloat y = clip.isFlipped ? NSMinY(page) + NSHeight(page) * 0.55 : NSMaxY(page) - NSHeight(page) * 0.55 - NSHeight(clip.bounds);
        [clip scrollToPoint:[clip constrainBoundsRect:NSMakeRect(NSMinX(clip.bounds), y, NSWidth(clip.bounds), NSHeight(clip.bounds))].origin];
        [view.documentView.enclosingScrollView reflectScrolledClipView:clip];
    }
    [upper.window layoutIfNeeded];
    // PDFKit takes the scrolled pages as its current pages.
    RunLoop();
}

// A Preview window split in two, set up as in TSDocument.nib and mainSplitPdfKitWindow.
typedef struct { NSWindow *window; NSSplitView *split; PDFView *upper, *lower; TSPreviewSplitDivider *keeper; } Preview;
static Preview MakePreview(PDFDocument *document, BOOL vertical, BOOL keeper, BOOL autoScales) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 786, 984)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
    split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    split.vertical = vertical;
    [window.contentView addSubview:split];
    PDFView *upper = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 786, 487)];
    PDFView *lower = [[PDFView alloc] initWithFrame:NSMakeRect(0, 496, 786, 488)];
    for (PDFView *view in @[upper, lower]) {
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        view.autoresizesSubviews = NO; view.wantsLayer = YES;
        view.document = document; view.displayMode = kPDFDisplaySinglePageContinuous;
        if (autoScales) view.autoScales = YES; else { view.autoScales = NO; view.scaleFactor = 1.0; }
        [split addSubview:view];
    }
    [split adjustSubviews];
    [window layoutIfNeeded];
    Preview p = {window, split, upper, lower, keeper ? [[TSPreviewSplitDivider alloc] initWithSplitView:split] : nil};
    ScrollParts(p.upper, p.lower);
    return p;
}
// The window's content runs under its toolbar, as the Preview window's on macOS 26 and later.
@interface GlassToolbar : NSObject <NSToolbarDelegate> @end
@implementation GlassToolbar
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = @"Item"; item.image = [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
    return item;
}
@end
static GlassToolbar *glassToolbar;
static void RunUnderToolbar(NSWindow *window) {
    if (!glassToolbar) glassToolbar = [GlassToolbar new];
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"glass"];
    toolbar.delegate = glassToolbar; window.toolbar = toolbar;
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    [window layoutIfNeeded];
}
// One drag of the divider through the positions, in a single mouse-down.
static void Drag(NSSplitView *split, NSArray<NSNumber *> *positions) {
    NSWindow *window = split.window;
    CGFloat half = split.dividerThickness / 2;
    NSPoint from = [split convertPoint:NSMakePoint(300, NSMaxY(split.subviews[0].frame) + half) toView:nil];
    for (NSNumber *position in positions)
        [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseDragged,
                                    [split convertPoint:NSMakePoint(300, position.doubleValue + half) toView:nil]) atStart:NO];
    [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseUp,
                                [split convertPoint:NSMakePoint(300, positions.lastObject.doubleValue + half) toView:nil]) atStart:NO];
    // TeXShop sees the press as it passes through -sendEvent:. Here it goes to the split view directly.
    [TSPreviewSplitDivider notePressAt:from inWindow:window];
    [split mouseDown:MouseEvent(window, NSEventTypeLeftMouseDown, from)];
    [window layoutIfNeeded];
}
// A view held by Auto Layout in each part, as the line along the active part: with it,
// the window lays itself out with Auto Layout, and NSSplitView leaves the sizes of the
// parts to its delegate.
static void UseAutoLayout(Preview p) {
    for (NSView *part in p.split.subviews) {
        NSView *line = [[NSView alloc] initWithFrame:part.bounds];
        line.translatesAutoresizingMaskIntoConstraints = NO;
        [part addSubview:line];
        [NSLayoutConstraint activateConstraints:@[
            [line.leadingAnchor constraintEqualToAnchor:part.leadingAnchor], [line.trailingAnchor constraintEqualToAnchor:part.trailingAnchor],
            [line.topAnchor constraintEqualToAnchor:part.safeAreaLayoutGuide.topAnchor], [line.bottomAnchor constraintEqualToAnchor:part.bottomAnchor]]];
    }
    [p.window layoutIfNeeded];
}
// The parts fill the split view: they line up with its edges, with the dividers between them.
static BOOL Fill(NSSplitView *split) {
    NSRect b = split.bounds; CGFloat t = split.dividerThickness, at = split.isVertical ? NSMinX(b) : NSMinY(b);
    for (NSView *part in split.subviews) {
        NSRect f = part.frame;
        if (split.isVertical ? (NSMinX(f) != at || NSMinY(f) != NSMinY(b) || NSHeight(f) != NSHeight(b))
                             : (NSMinY(f) != at || NSMinX(f) != NSMinX(b) || NSWidth(f) != NSWidth(b))) return NO;
        at = (split.isVertical ? NSMaxX(f) : NSMaxY(f)) + t;
    }
    return at - t == (split.isVertical ? NSMaxX(b) : NSMaxY(b));
}
// The window keeps its top edge, as when its bottom edge is dragged.
static void SetWindowSize(NSWindow *window, CGFloat width, CGFloat height) {
    NSRect frame = window.frame; CGFloat top = NSMaxY(frame);
    frame.size = NSMakeSize(width, height); frame.origin.y = top - height;
    [window setFrame:frame display:NO];
    [window layoutIfNeeded];
}

// Measures the marked texts at each step of a resize: before the keeper (what PDFKit
// did) and after it (what is shown).
static PDFView *watchedUpper, *watchedLower; static Mark upperMark, lowerMark;
static CGFloat worstBefore, worstAfter; static int steps;
@interface Watcher : NSObject @end
@implementation Watcher
- (void)before:(NSNotification *)n {
    worstBefore = fmax(worstBefore, fmax(fabs(Off(watchedUpper, upperMark)), fabs(Off(watchedLower, lowerMark))));
}
- (void)after:(NSNotification *)n {
    steps++;
    worstAfter = fmax(worstAfter, fmax(fabs(Off(watchedUpper, upperMark)), fabs(Off(watchedLower, lowerMark))));
}
@end
static void Watch(Preview p) {
    watchedUpper = p.upper; watchedLower = p.lower;
    upperMark = TopMark(p.upper); lowerMark = TopMark(p.lower);
    worstBefore = worstAfter = 0; steps = 0;
}
// PDFKit aligns the pages to half units of the document, which are scaled in the view.
// The keeper and this test each read their place at such an aligned position, and the
// keeper keeps its place through moves of less than a point, so at the scale of fitting
// the width a part may be off by up to a unit times the scale (measured on macOS 14, 15
// and 26: up to 0.8pt at a scale of 1.35). Such offsets do not add up.
static CGFloat Slack(PDFView *view) { return fmax(1, view.scaleFactor) + 0.05; }
static BOOL Kept(Preview p) { return fabs(Off(p.upper, upperMark)) <= Slack(p.upper) && fabs(Off(p.lower, lowerMark)) <= Slack(p.lower); }

// Up to macOS 26, AppKit gives the top part a content inset as large as the change of the
// window's height while the window is resized, and takes it away afterwards.
static NSEdgeInsets (*nativeInsets)(id, SEL);
static __weak NSScrollView *transientScroll; static CGFloat transientInset;
static NSEdgeInsets TransientInsets(NSScrollView *self, SEL _cmd) {
    NSEdgeInsets insets = nativeInsets(self, _cmd);
    if (self == transientScroll) insets.top += transientInset;
    return insets;
}

static NSEvent *CurrentEvent;
static NSEvent *TestCurrentEvent(id application, SEL selector) { return CurrentEvent; }

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    nativeInsets = (NSEdgeInsets (*)(id, SEL))method_setImplementation(
        class_getInstanceMethod(NSScrollView.class, @selector(contentInsets)), (IMP)TransientInsets);
    Check(INSTALLED, @"the Preview window installs the divider keeper when it splits");
    PDFDocument *document = MakeDocument();

    // Which resizes count as divider drags.
    {
        Preview p = MakePreview(document, NO, YES, NO);
        NSSplitView *split = p.split;
        NSNotification *note = [NSNotification notificationWithName:NSSplitViewWillResizeSubviewsNotification object:split
                                                          userInfo:@{@"NSSplitViewDividerIndex": @0}];
        CGFloat half = split.dividerThickness / 2;
        NSPoint onDivider = [split convertPoint:NSMakePoint(300, NSMaxY(split.subviews[0].frame) + half) toView:nil];
        NSPoint onPage = [split convertPoint:NSMakePoint(300, NSMidY(split.subviews[0].frame)) toView:nil];
        [TSPreviewSplitDivider notePressAt:onDivider inWindow:p.window];
        Check(![TSPreviewSplitDivider isDividerDrag:note],
              @"a resize of the window, without a mouse drag, is not a divider drag");
        Method current = class_getInstanceMethod(NSApplication.class, @selector(currentEvent));
        IMP originalCurrent = method_setImplementation(current, (IMP)TestCurrentEvent);
        CurrentEvent = MouseEvent(p.window, NSEventTypeLeftMouseDragged, NSMakePoint(20, 20));
        Check([TSPreviewSplitDivider isDividerDrag:note], @"a resize during a drag that started on the divider is a divider drag");
        [TSPreviewSplitDivider notePressAt:onPage inWindow:p.window];
        Check(![TSPreviewSplitDivider isDividerDrag:note],
              @"a resize by the program during a drag that started elsewhere is not a divider drag");
        // A press on the page a few points beside a thick divider is a press on the page.
        NSRect upperFrame = split.subviews[0].frame;
        [TSPreviewSplitDivider notePressAt:[split convertPoint:NSMakePoint(300, NSMaxY(upperFrame) - 3) toView:nil] inWindow:p.window];
        Check(![TSPreviewSplitDivider isDividerDrag:note] || split.dividerStyle == NSSplitViewDividerStyleThin,
              @"a press on the page beside the divider is not on the divider");
        // In a window whose content runs under the title bar, a press on the title bar over a divider
        // goes to the title bar.
        {
            NSWindow *full = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                backing:NSBackingStoreBuffered defer:NO];
            NSSplitView *sides = [[NSSplitView alloc] initWithFrame:full.contentView.bounds];
            sides.vertical = YES;
            sides.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [sides addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, NSHeight(sides.bounds))]];
            [sides addSubview:[[NSView alloc] initWithFrame:NSMakeRect(300, 0, 300, NSHeight(sides.bounds))]];
            [sides adjustSubviews];
            [full.contentView addSubview:sides];
            NSNotification *sidesNote = [NSNotification notificationWithName:NSSplitViewWillResizeSubviewsNotification object:sides
                                                                    userInfo:@{@"NSSplitViewDividerIndex": @0}];
            CGFloat seam = NSMaxX(sides.subviews[0].frame) + sides.dividerThickness / 2;
            NSRect layout = [full.contentView convertRect:full.contentView.safeAreaRect toView:nil];
            CurrentEvent = MouseEvent(full, NSEventTypeLeftMouseDragged, NSMakePoint(20, 20));
            [TSPreviewSplitDivider notePressAt:[sides convertPoint:NSMakePoint(seam, 200) toView:nil] inWindow:full];
            Check(NSMaxY(layout) < NSMaxY(full.contentView.frame) && [TSPreviewSplitDivider isDividerDrag:sidesNote],
                  @"a press on a divider under the title bar's height drags it");
            [TSPreviewSplitDivider notePressAt:NSMakePoint([sides convertPoint:NSMakePoint(seam, 0) toView:nil].x, NSMaxY(layout) + 5) inWindow:full];
            Check(![TSPreviewSplitDivider isDividerDrag:sidesNote], @"a press on the title bar over the divider does not drag it");
            [TSPreviewSplitDivider notePressAt:NSMakePoint([sides convertPoint:NSMakePoint(seam, 0) toView:nil].x, NSMaxY(layout)) inWindow:full];
            Check([TSPreviewSplitDivider isDividerDrag:sidesNote], @"a press on the top line of the content over the divider drags it");
            CurrentEvent = MouseEvent(p.window, NSEventTypeLeftMouseDragged, NSMakePoint(20, 20));
        }
        // A split view inside the part of another one: a press on the outer divider at the height of the
        // inner one drags the outer split view.
        {
            NSView *upperPart = split.subviews[0];
            NSSplitView *inner = [[NSSplitView alloc] initWithFrame:upperPart.bounds];
            inner.vertical = YES;
            NSView *left = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(upperPart.bounds) / 2, NSHeight(upperPart.bounds))];
            NSView *right = [[NSView alloc] initWithFrame:NSMakeRect(NSWidth(upperPart.bounds) / 2, 0, NSWidth(upperPart.bounds) / 2, NSHeight(upperPart.bounds))];
            [inner addSubview:left];
            [inner addSubview:right];
            [inner adjustSubviews];
            [upperPart addSubview:inner];
            CGFloat seam = NSMaxX(inner.subviews[0].frame) + inner.dividerThickness / 2;
            [TSPreviewSplitDivider notePressAt:[split convertPoint:NSMakePoint(seam, NSMaxY(upperFrame) + split.dividerThickness / 2) toView:nil]
                                      inWindow:p.window];
            Check([TSPreviewSplitDivider isDividerDrag:note],
                  @"a press on the divider where a divider of an inner split view ends drags the outer one");
            [inner removeFromSuperview];
        }
        NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 200) styleMask:NSWindowStyleMaskTitled
                                                        backing:NSBackingStoreBuffered defer:YES];
        [TSPreviewSplitDivider notePressAt:onDivider inWindow:other];
        Check(![TSPreviewSplitDivider isDividerDrag:note],
              @"a press at the same place in another window does not make a drag of this divider");
        [TSPreviewSplitDivider notePressAt:onDivider inWindow:p.window];
        CurrentEvent = MouseEvent(p.window, NSEventTypeLeftMouseUp, NSMakePoint(20, 20));
        Check(![TSPreviewSplitDivider isDividerDrag:note], @"a resize after the button is released is not a divider drag");
        // A press in a window TeXShop does not find is on none of its dividers.
        CurrentEvent = MouseEvent(p.window, NSEventTypeLeftMouseDragged, NSMakePoint(20, 20));
        [TSPreviewSplitDivider notePressAt:onDivider inWindow:p.window];
        [TSPreviewSplitDivider noteMouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:onDivider modifierFlags:0
            timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1]];
        Check(![TSPreviewSplitDivider isDividerDrag:note], @"a press in a window that is not found leaves no divider pressed");
        [TSPreviewSplitDivider notePressAt:onDivider inWindow:p.window];
        method_setImplementation(current, originalCurrent);
    }

    Watcher *watcher = [Watcher new];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNumber *autoScales in @[@NO, @YES]) {
        NSString *how = autoScales.boolValue ? @" (fit to width)" : @" (fixed scale)";
        // The watcher sees each step before the keeper, as it is registered first.
        Preview p = MakePreview(document, NO, NO, autoScales.boolValue);
        [center addObserver:watcher selector:@selector(before:) name:NSSplitViewDidResizeSubviewsNotification object:p.split];
        p.keeper = [[TSPreviewSplitDivider alloc] initWithSplitView:p.split];
        [center addObserver:watcher selector:@selector(after:) name:NSSplitViewDidResizeSubviewsNotification object:p.split];
        Watch(p);
        CGFloat lowerTopInWindow = NSMaxY([p.lower convertRect:p.lower.bounds toView:nil]);

        NSMutableArray<NSNumber *> *path = [NSMutableArray array];
        for (CGFloat y = 500; y <= 700; y += 25) [path addObject:@(y)];
        Drag(p.split, path);
        Check(Kept(p) && NSHeight(p.upper.frame) > 650 && NSMaxY([p.lower convertRect:p.lower.bounds toView:nil]) < lowerTopInWindow,
              [@"dragging the divider down keeps the top of the upper part, and the lower part's text moves with the divider" stringByAppendingString:how]);
        // One drag, in steps: down past the bottom of the window, up past its top, and back.
        [path removeAllObjects];
        CGFloat height = NSHeight(p.split.bounds);
        for (CGFloat y = 700; y <= height + 30; y += 13) [path addObject:@(y)];
        for (CGFloat y = height + 30; y >= -30; y -= 13) [path addObject:@(y)];
        for (CGFloat y = -30; y <= 440; y += 13) [path addObject:@(y)];
        Drag(p.split, path);
        printf("drag%s: %d steps; the text at the tops moved %.2f pt before the keeper and %.2f pt as shown\n",
               how.UTF8String, steps, worstBefore, worstAfter);
        Check(steps > 100, [@"the drag went through many steps" stringByAppendingString:how]);
        Check(worstBefore <= 0.5, [@"PDFKit does not scroll the parts away at any step of the drag" stringByAppendingString:how]);
        Check(worstAfter <= 0.5, [@"at every step of the drag, the text at the top of both parts stays where it is" stringByAppendingString:how]);
        Check(Kept(p) && fabs(NSHeight(p.upper.frame) - 440) < 4,
              [@"after pushing each part to no height, both come back with the same text at the top" stringByAppendingString:how]);
        RunLoop();
        Check(p.upper.postsFrameChangedNotifications && p.lower.postsFrameChangedNotifications,
              [@"PDFKit hears about the new sizes once the drag is over" stringByAppendingString:how]);
        Check(Kept(p) && NSEqualSizes(p.upper.documentView.enclosingScrollView.frame.size, p.upper.bounds.size) &&
              NSEqualSizes(p.lower.documentView.enclosingScrollView.frame.size, p.lower.bounds.size),
              [@"after the drag both parts keep their text and their scroll views fill them" stringByAppendingString:how]);

        // Changing the height of the window.
        ScrollParts(p.upper, p.lower);
        Watch(p);
        CGFloat upperHeight = NSHeight(p.upper.frame);
        for (NSNumber *h in @[@900, @760, @1040, @980])
            SetWindowSize(p.window, 786, h.doubleValue);
        printf("window height%s: %d steps; the text at the tops moved %.2f pt\n", how.UTF8String, steps, worstAfter);
        Check(steps >= 4 && worstAfter <= fmax(Slack(p.upper), Slack(p.lower)) && Kept(p) && NSHeight(p.upper.frame) != upperHeight,
              [@"changing the height of the window keeps the text at the top of both parts" stringByAppendingString:how]);
        RunLoop();
        Check(Kept(p) && p.upper.postsFrameChangedNotifications && p.lower.postsFrameChangedNotifications,
              [@"after the window was resized both parts keep their text, and PDFKit has seen the sizes" stringByAppendingString:how]);
        // And its width with it.
        ScrollParts(p.upper, p.lower);
        Watch(p);
        SetWindowSize(p.window, 700, 880);
        SetWindowSize(p.window, 820, 1000);
        RunLoop();
        Check(Kept(p), [@"changing the width and the height of the window keeps the text at the top of both parts" stringByAppendingString:how]);
        // A content inset the top part has only while the window is resized.
        ScrollParts(p.upper, p.lower);
        Watch(p);
        transientScroll = p.upper.documentView.enclosingScrollView;
        for (NSNumber *h in @[@920, @1080, @960, @1030, @975, @1000]) {
            transientInset = fabs(NSHeight(p.window.frame) - h.doubleValue);
            SetWindowSize(p.window, 820, h.doubleValue);
            transientInset = 0;
            RunLoop();
        }
        transientScroll = nil;
        printf("window height with a passing content inset%s: the text at the tops is %.2f and %.2f pt away\n", how.UTF8String,
               Off(p.upper, upperMark), Off(p.lower, lowerMark));
        Check(Kept(p), [@"a content inset the top part has only during the resize does not move its text" stringByAppendingString:how]);
        [center removeObserver:watcher];
    }

    // A window whose content runs under the toolbar (macOS 26 and later): the top part has a
    // lasting top inset, the band under the toolbar. Dragging the divider and changing the
    // height of the window keep the text at the top of both parts.
    if (@available(macOS 26.0, *)) for (NSNumber *autoScales in @[@NO, @YES]) {
        NSString *how = autoScales.boolValue ? @" (full-size window, fit to width)" : @" (full-size window, fixed scale)";
        Preview p = MakePreview(document, NO, YES, autoScales.boolValue);
        RunUnderToolbar(p.window); RunLoop();
        CGFloat band = p.upper.documentView.enclosingScrollView.contentInsets.top;
        Check(band > 20 && p.lower.documentView.enclosingScrollView.contentInsets.top == 0,
              [@"only the top part has the band under the toolbar as its top inset" stringByAppendingString:how]);
        ScrollParts(p.upper, p.lower);
        Watch(p);
        NSMutableArray<NSNumber *> *path = [NSMutableArray array];
        for (CGFloat y = 500; y <= 700; y += 25) [path addObject:@(y)];
        for (CGFloat y = 700; y >= 300; y -= 25) [path addObject:@(y)];
        Drag(p.split, path);
        RunLoop();
        Check(Kept(p) && worstAfter <= 0.5, [NSString stringWithFormat:@"dragging the divider keeps both tops%@ (%.2f pt)", how, worstAfter]);
        ScrollParts(p.upper, p.lower);
        Watch(p);
        for (NSNumber *h in @[@900, @760, @1040, @980]) { SetWindowSize(p.window, 786, h.doubleValue); RunLoop(); }
        printf("window height%s: the text at the tops is %.2f and %.2f pt away\n", how.UTF8String, Off(p.upper, upperMark), Off(p.lower, lowerMark));
        Check(Kept(p), [@"changing the height of the window keeps both tops" stringByAppendingString:how]);
        Check(fabs(p.upper.documentView.enclosingScrollView.contentInsets.top - band) < 0.5,
              [@"the band under the toolbar stays the same through the resizes" stringByAppendingString:how]);
    }

    // An unsplit window, or one split side by side, is resized as before.
    for (NSNumber *vertical in @[@NO, @YES]) {
        Preview with = MakePreview(document, vertical.boolValue, YES, NO), without = MakePreview(document, vertical.boolValue, NO, NO);
        Preview *both[] = {&with, &without};
        if (!vertical.boolValue)
            for (int k = 0; k < 2; k++) { [both[k]->lower removeFromSuperview]; [both[k]->split adjustSubviews]; [both[k]->window layoutIfNeeded]; }
        BOOL same = YES;
        for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(786, 900)], [NSValue valueWithSize:NSMakeSize(700, 760)],
                                [NSValue valueWithSize:NSMakeSize(786, 1040)]]) {
            for (int k = 0; k < 2; k++) SetWindowSize(both[k]->window, size.sizeValue.width, size.sizeValue.height);
            RunLoop();
            for (NSUInteger i = 0; i < with.split.subviews.count; i++) {
                PDFView *a = (PDFView *)with.split.subviews[i], *b = (PDFView *)without.split.subviews[i];
                same = same && NSEqualRects(a.frame, b.frame) && NSEqualPoints(Clip(a).bounds.origin, Clip(b).bounds.origin);
            }
        }
        Check(same, vertical.boolValue ? @"resizing a window split side by side is left as it was"
                                       : @"resizing an unsplit window is left as it was");
    }
    // The parts of a window split into a top and a bottom part get the same sizes as before.
    {
        Preview with = MakePreview(document, NO, YES, NO), without = MakePreview(document, NO, NO, NO);
        Preview *both[] = {&with, &without};
        BOOL same = YES;
        for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(786, 900)], [NSValue valueWithSize:NSMakeSize(700, 640)]]) {
            for (int k = 0; k < 2; k++) SetWindowSize(both[k]->window, size.sizeValue.width, size.sizeValue.height);
            for (NSUInteger i = 0; i < 2; i++)
                same = same && NSEqualRects(with.split.subviews[i].frame, without.split.subviews[i].frame);
        }
        RunLoop();
        Check(same, @"resizing the window gives the parts the same sizes as before");
    }

    // A window that uses Auto Layout, as the Preview window with its line along the active part (#47).
    for (NSNumber *vertical in @[@NO, @YES]) for (NSNumber *split in @[@YES, @NO]) {
        if (vertical.boolValue && !split.boolValue) continue;
        NSString *how = !split.boolValue ? @" (unsplit)" : vertical.boolValue ? @" (side by side)" : @" (top and bottom)";
        Preview p = MakePreview(document, vertical.boolValue, YES, NO);
        if (!split.boolValue) { [p.lower removeFromSuperview]; [p.split adjustSubviews]; }
        UseAutoLayout(p);
        RunLoop();
        ScrollParts(p.upper, p.lower);
        Watch(p);
        CGFloat share = vertical.boolValue ? NSWidth(p.upper.frame) / NSWidth(p.split.bounds) : NSHeight(p.upper.frame) / NSHeight(p.split.bounds);
        BOOL fill = YES, kept = YES;
        for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(1186, 984)], [NSValue valueWithSize:NSMakeSize(1186, 760)],
                                [NSValue valueWithSize:NSMakeSize(700, 1040)], [NSValue valueWithSize:NSMakeSize(900, 900)]]) {
            SetWindowSize(p.window, size.sizeValue.width, size.sizeValue.height);
            fill = fill && Fill(p.split);
            RunLoop();
            fill = fill && Fill(p.split);
            if (split.boolValue && !vertical.boolValue) kept = kept && Kept(p);
            for (NSView *part in p.split.subviews) {
                NSScrollView *scroll = ((PDFView *)part).documentView.enclosingScrollView;
                fill = fill && NSEqualSizes(scroll.frame.size, part.bounds.size);
            }
        }
        CGFloat newShare = vertical.boolValue ? NSWidth(p.upper.frame) / NSWidth(p.split.bounds) : NSHeight(p.upper.frame) / NSHeight(p.split.bounds);
        printf("Auto Layout%s: the first part has %.3f of the split view, before %.3f\n", how.UTF8String, newShare, share);
        Check(fill, [@"with Auto Layout in the window, the parts and their scroll views follow the width and the height of the window" stringByAppendingString:how]);
        Check(fabs(newShare - share) < 0.01, [@"with Auto Layout in the window, the first part keeps its share of the window" stringByAppendingString:how]);
        if (split.boolValue && !vertical.boolValue) {
            Check(kept, @"with Auto Layout in the window, resizing the window keeps the text at the top of both parts");
            // Dragging the divider.
            ScrollParts(p.upper, p.lower);
            Watch(p);
            NSMutableArray<NSNumber *> *path = [NSMutableArray array];
            for (CGFloat y = 450; y <= 650; y += 25) [path addObject:@(y)];
            for (CGFloat y = 650; y >= 300; y -= 25) [path addObject:@(y)];
            Drag(p.split, path);
            BOOL filled = Fill(p.split);
            RunLoop();
            printf("Auto Layout drag: the text at the tops is %.2f and %.2f pt away; the upper part is %.1f pt high\n",
                   Off(p.upper, upperMark), Off(p.lower, lowerMark), NSHeight(p.upper.frame));
            Check(filled && Fill(p.split) && fabs(NSHeight(p.upper.frame) - 300) < 4 && Kept(p),
                  @"with Auto Layout in the window, dragging the divider moves it and keeps the text at the top of both parts");
        }
    }

    // Fit to Window after the window was split and unsplit (#50): the line along the active
    // part came with the split and stays in the part that remains, so the window still uses
    // Auto Layout, and the magnification follows the size of the window.
    for (NSNumber *continuous in @[@YES, @NO]) {
        NSString *how = continuous.boolValue ? @" (continuous pages)" : @" (single page)";
        Preview p = MakePreview(document, NO, YES, YES);
        for (PDFView *view in @[p.upper, p.lower])
            view.displayMode = continuous.boolValue ? kPDFDisplaySinglePageContinuous : kPDFDisplaySinglePage;
        UseAutoLayout(p);
        RunLoop();
        [p.lower removeFromSuperview];
        [p.split adjustSubviews];
        [p.window layoutIfNeeded];
        RunLoop();
        SetWindowSize(p.window, 786, 984);
        RunLoop();
        CGFloat wide = p.upper.scaleFactor;
        // Narrower; then, for a single page, which fits its height too, also lower.
        SetWindowSize(p.window, 600, 984);
        RunLoop();
        CGFloat narrow = p.upper.scaleFactor;
        BOOL fill = Fill(p.split) && NSEqualSizes(p.upper.documentView.enclosingScrollView.frame.size, p.upper.bounds.size);
        CGFloat low = narrow;
        if (!continuous.boolValue) {
            SetWindowSize(p.window, 600, 500);
            RunLoop();
            low = p.upper.scaleFactor;
            fill = fill && Fill(p.split);
        }
        printf("Fit to Window after a split%s: magnification %.3f wide, %.3f narrow, %.3f low\n", how.UTF8String, wide, narrow, low);
        Check(p.upper.autoScales && fill && narrow < wide * 0.9 && (continuous.boolValue || low < narrow * 0.9),
              [@"after the window was split and unsplit, the part that remains follows the window and Fit to Window its size" stringByAppendingString:how]);
    }

    // The last page cannot scroll past its end: the lower part shows its bottom.
    {
        Preview p = MakePreview(document, NO, YES, NO);
        // To the end of the document (goToPage: does not move a part offscreen on macOS 14 and 15).
        NSClipView *clip = Clip(p.lower); NSRect end = clip.bounds;
        end.origin.y = clip.isFlipped ? 1e7 : -1e7;
        [clip scrollToPoint:[clip constrainBoundsRect:end].origin];
        [p.lower.documentView.enclosingScrollView reflectScrolledClipView:clip];
        [p.window layoutIfNeeded];
        Check([document indexForPage:[p.lower pageForPoint:NSMakePoint(NSMidX(p.lower.bounds), NSMidY(p.lower.bounds)) nearest:YES]] == 7,
              @"the lower part shows the end of the document before the drag");
        Drag(p.split, @[@450, @400, @500]);
        RunLoop();
        NSRect b = p.lower.bounds;
        Check([document indexForPage:[p.lower pageForPoint:NSMakePoint(NSMidX(b), NSMinY(b) + 0.5) nearest:YES]] == 7,
              @"at the end of the document the lower part still shows the last page");
    }

    // Moving the divider from the program leaves the parts to PDFKit.
    {
        Preview p = MakePreview(document, NO, YES, NO), q = MakePreview(document, NO, NO, NO);
        [p.split setPosition:600 ofDividerAtIndex:0]; [q.split setPosition:600 ofDividerAtIndex:0];
        [p.window layoutIfNeeded]; [q.window layoutIfNeeded];
        RunLoop();
        Check(NSEqualPoints(Clip(p.upper).bounds.origin, Clip(q.upper).bounds.origin) &&
              NSEqualPoints(Clip(p.lower).bounds.origin, Clip(q.lower).bounds.origin),
              @"a move of the divider by the program is left to PDFKit");
    }

    // A drag in a window split side by side is left alone.
    {
        Preview p = MakePreview(document, YES, YES, NO), q = MakePreview(document, YES, NO, NO);
        Preview *both[] = {&p, &q};
        for (int k = 0; k < 2; k++) {
            NSWindow *w = both[k]->window; NSSplitView *s = both[k]->split;
            NSPoint from = [s convertPoint:NSMakePoint(NSMaxX(s.subviews[0].frame) + s.dividerThickness / 2, 300) toView:nil];
            NSPoint to = [s convertPoint:NSMakePoint(250, 300) toView:nil];
            [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseDragged, to) atStart:NO];
            [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, to) atStart:NO];
            [TSPreviewSplitDivider notePressAt:from inWindow:w];
            [s mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
            [w layoutIfNeeded];
            RunLoop();
        }
        Check(NSEqualRects(p.upper.frame, q.upper.frame) && NSEqualPoints(Clip(p.upper).bounds.origin, Clip(q.upper).bounds.origin) &&
              NSEqualPoints(Clip(p.lower).bounds.origin, Clip(q.lower).bounds.origin),
              @"a drag in a window split side by side is left as it was");
    }

    if (failures) return 1;
    printf("PASS: both Preview parts keep their tops when the divider is dragged or the window height changes, and follow the window also under Auto Layout; other resizes are left alone\n");
} return 0; }
'''.replace('INSTALLED', 'YES' if installed else 'NO')

with tempfile.TemporaryDirectory(prefix='texshop-preview-split-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='latin1')
    (tmp / 'TSPreviewSplitDivider.m').write_text(text['TSPreviewSplitDivider.m'], encoding='latin1')
    build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-mmacosx-version-min=14.0', '-framework', 'Cocoa', '-framework', 'Quartz', *include_args(root),
                            '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSPreviewSplitDivider.m'), str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'),
                            '-o', str(tmp / 'probe')], capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-2000:])
    if args.binary:
        import shutil
        shutil.copy2(tmp / 'probe', args.binary)
        sys.exit(0)
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=300)
    print(result.stdout, end='')
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        print(result.stderr)
        sys.exit('FAIL')
