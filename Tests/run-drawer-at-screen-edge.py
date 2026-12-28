#!/usr/bin/env python3
"""In full screen the drawer comes out while the pointer rests at the edge of the screen (#122).

The production TSDrawerAtScreenEdge.m and TSDocumentWindowGlass.m run with windows that are never ordered on
screen and only tell that they are in full screen, with a drawer that tells its state as AppKit does, 0.3 seconds
behind, and with a pointer and mouse buttons that the test sets.
"""
from pathlib import Path
import argparse
import os
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from production_fragments import closing_brace
from source_tree import include_args, source_file

MUTATIONS = {
    'no-setting': ('return [NSUserDefaults.standardUserDefaults boolForKey:DrawerAtScreenEdgeKey] && NSApp', 'return NSApp'),
    'at-once': ('now - _since >= TSRestBeforeOpening', 'YES'),
    'old-reason': ('                _closedAsPointerLeft = NO;\n', ''),
    'typing-elsewhere': (' && [(NSText *)responder isDescendantOf:content]', ''),
    'late': ('TSRestBeforeOpening = 0.1;', 'TSRestBeforeOpening = 0.3;'),
    'stays-away': ('_hasToLeave = !_closedAsPointerLeft && ', '_hasToLeave = '),
    'does-not-turn-back': ('                TSDrawerSlide(drawer, YES);\n', ''),
    'other-side': ('.fullScreenDrawerEdge == NSMaxXEdge)', '.fullScreenDrawerEdge != NSMaxXEdge)'),
    'during-a-drag': ('NSEvent.pressedMouseButtons == 0 && window.attachedSheet', 'window.attachedSheet'),
    'after-a-drag': ('        _hasToLeave = NSEvent.pressedMouseButtons != 0;\n', ''),
    'split-view': ('        && NSWidth(window.frame) >= NSWidth(screen.frame)\n', ''),
    'folded-preview': ('        && ((id<TSDrawerWindow>)window).showsPreviewOfDrawer;', ';'),
    'closes-while-typing': (' || [self isTypingInDrawer:drawer])', ')'),
    'closes-while-dragging': (' || NSEvent.pressedMouseButtons != 0 || [self isTyping', ' || [self isTyping'),
    'never-closes': ('now - _since >= TSTimeBeforeClosing', 'NO'),
    'comes-back-at-once': ('    _hasToLeave = !_closedAsPointerLeft && [self pointerIsAtEdge];\n', ''),
    'stays-after-full-screen': ('    if (TSDrawerFollowsPointer(drawer))\n        [self closeDrawer:drawer];\n', ''),
    'command-closes': ('        TSDrawerSetFollowsPointer(drawer, NO);\n        [TSEdge', '        [TSEdge'),
    'command-lost': ('                [drawer open];\n            }', '            }'),
    'kept-but-hidden': ('        // Also from its way out.\n        TSDrawerSlide(drawer, YES);\n', ''),
    'command-does-not-turn-back': ('TSDrawerSlide(drawer, TSDrawerIsSentAway(drawer));', 'TSDrawerSlide(drawer, NO);'),
    'second-command-lost': ('drawer.state == NSDrawerOpenState || drawer.state == NSDrawerOpeningState;\n    if (out', 'drawer.state == NSDrawerOpenState;\n    if (out'),
    'not-after-a-failed-exit': (', TSWindowDidFailToExitFullScreenNotification]', ']'),
    'looks-on-without-the-setting': ('_hasToLeave || ![self windowTakesPart] || ', '_hasToLeave || '),
    'looks-on-after-closing': ('            [TSEdgeFollowerOf(notification.object) rest];\n', ''),
    'keys-stay-in-the-drawer': ('        [view.window makeFirstResponder:view];\n', ''),
    'takes-keys-from-a-kept-drawer': ('    if (!TSDrawerFollowsPointer(view.window.drawers.firstObject))\n        return;\n', ''),
    'through-the-toolbar': ('NSInsetRect(edge, 0, TSCornerHeight)', 'NSMakeRect(NSMinX(edge), NSMinY(edge) + TSCornerHeight, NSWidth(edge), NSHeight(edge) - TSCornerHeight)'),
    'at-the-lower-corner': ('NSInsetRect(edge, 0, TSCornerHeight)', 'NSMakeRect(NSMinX(edge), NSMinY(edge), NSWidth(edge), NSHeight(edge) - TSCornerHeight)'),
    'never-came-out': ('        TSDrawerSetFollowsPointer(drawer, NO);\n        return NO;\n', '        return NO;\n'),
    'asked-for-in-vain': ('        TSDrawerSlide(drawer, YES);\n        [drawer.parentWindow invalidateRestorableState];\n    } else if', '        ;\n    } else if'),
    'asked-for-too-late': ('        // Already unseen there, and AppKit does not open it before it has closed.\n        objc_setAssociatedObject(drawer, TSOpensAgainKey, @YES,', '        objc_setAssociatedObject(drawer, TSOpensAgainKey, nil,'),
    'opened-too-late': ('        TSDrawerAskFor(drawer);\n        return;\n', '        return;\n'),
    'only-in-full-screen': (' || TSDrawerIsSentAway(drawer))) {', ')) {'),
    'cannot-take-it-back': ('        objc_setAssociatedObject(drawer, TSOpensAgainKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);\n        return;', '        return;'),
    'glass:jumps-when-turning-back': ('            start = [[layer.presentationLayer ?: layer valueForKeyPath:path] doubleValue];', '            ;'),
    'glass:left-past-the-edge': ('    if (!moves)\n        [layer removeAnimationForKey:TSDrawerSlideName];\n', ''),
    'glass:takes-clicks-on-its-way-out': ('    TSDrawerIgnoreClicks(drawer, !shown);\n', ''),
    'glass:ignores-clicks-ever-after': ('    TSDrawerIgnoreClicks(drawer, NO);\n', ''),
    'glass:opens-after-leaving': ('        if (TSDrawerIsSentAway(drawer))\n            TSDrawerSlide(drawer, NO);\n        else\n            TSEndDrawerSlide', '            TSEndDrawerSlide'),
    'glass:slides-the-other-way': ('? NSWidth(drawerWindow.frame) : -NSWidth(drawerWindow.frame);', '? -NSWidth(drawerWindow.frame) : NSWidth(drawerWindow.frame);'),
    'glass:back-before-it-is-hidden': ('        slide.removedOnCompletion = shown;\n', ''),
    'place:counts-as-open-on-its-way-out': (' || TSDrawerIsSentAway(drawer) ? NSDrawerClosedState', ' ? NSDrawerClosedState'),
    'search:does-not-ask-for-it': ('    TSDrawerAskFor(drawer);\n', ''),
    'focus-without-a-search': ('        owner->focusDrawerSearchWhenOpen = NO;\n', '        ;\n'),
    'focus-of-the-other-part': ('        owner->focusDrawerSearchWhenOpen = NO;', '        self->focusDrawerSearchWhenOpen = NO;'),
    'menu-only-toggles': ('TSDrawerToggle(_drawer, self);', '[_drawer toggle: self];'),
    'always-right': ('return side != nil && side == side.superview.subviews.firstObject ? NSMinXEdge : NSMaxXEdge;', 'return NSMaxXEdge;'),
    'folded-not-told': ('return ![self.myDocument.fullSplitDivider isFolded:NO];', 'return YES;'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = source_file(root, 'TSDrawerAtScreenEdge.m').read_text()
glass = source_file(root, 'TSDocumentWindowGlass.m').read_text()
place = source_file(root, 'TSDrawerPlace.h').read_text()


def method(name, signature):
    text = source_file(root, name).read_text(encoding='latin1')
    assert text.count(signature) == 1, f'{signature!r} is not in {name} once'
    begin = text.index(signature)
    return text[begin:closing_brace(text, text.index('{', begin))]


# What the menu command and the single window have of their own.
command = method('MyPDFKitView.m', '- (IBAction) toggleDrawer: (id) sender\n')
search = method('MyPDFKitView.m', '- (void)focusDrawerSearchField\n') + '\n' + method('MyPDFKitView.m', '- (void)previewDrawerDidOpen:(NSNotification *)notification\n')
sides = method('TSFullSplitWindow.m', '- (NSRectEdge)fullScreenDrawerEdge\n') + '\n' + method('TSFullSplitWindow.m', '- (BOOL)showsPreviewOfDrawer\n')
if args.mutation:
    mutation = MUTATIONS[args.mutation]
    if args.mutation in ('menu-only-toggles', 'focus-without-a-search', 'focus-of-the-other-part'):
        command = replace_counted(command, *mutation, args.mutation)
    elif args.mutation in ('always-right', 'folded-not-told'):
        sides = replace_counted(sides, *mutation, args.mutation)
    elif args.mutation.startswith('search:'):
        search = replace_counted(search, *mutation, args.mutation)
    elif args.mutation.startswith('glass:'):
        glass = replace_counted(glass, *mutation, args.mutation)
    elif args.mutation.startswith('place:'):
        place = replace_counted(place, *mutation, args.mutation)
    else:
        source = replace_counted(source, *mutation, args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import "TSDocumentWindowGlass.h"
#import "TSDrawerAtScreenEdge.h"
#import "TestAppKitIsolation.h"

NSString *DrawerAtScreenEdgeKey = @"DrawerAtScreenEdge";
static NSPoint pointer;
static NSUInteger buttons;
static BOOL still;
static NSInteger underPointer;
static BOOL active = YES;

@interface Window : NSWindow <TSDrawerWindow>
@property (copy) NSArray<NSDrawer *> *itsDrawers;
@property NSRectEdge side;
@property BOOL folded, windowed;
@property NSUInteger madeKey;
@end
@implementation Window
- (NSWindowStyleMask)styleMask { return super.styleMask | (self.windowed ? 0 : NSWindowStyleMaskFullScreen); }
- (NSArray *)drawers { return self.itsDrawers; }
- (BOOL)isOnActiveSpace { return YES; }
- (NSRectEdge)fullScreenDrawerEdge { return self.side; }
- (BOOL)showsPreviewOfDrawer { return !self.folded; }
- (void)makeKeyWindow { self.madeKey++; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen { return frame; }
@end
@interface Child : NSWindow
@property BOOL key;
@end
@implementation Child
- (BOOL)isKeyWindow { return self.key; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen { return frame; }
@end

static void Post(NSString *name, id object) { [NSNotificationCenter.defaultCenter postNotificationName:name object:object]; }
// Opens and closes as AppKit does: late, and not while it is on its way.
@interface Drawer : NSDrawer
@property NSInteger itsState;
@property (weak) Window *itsWindow;
@property (strong) NSView *itsContent;
@property NSUInteger openings;
@property NSTimeInterval openingTime;
@property BOOL seen;
@end
@implementation Drawer
- (NSInteger)state { return self.itsState; }
- (NSRectEdge)edge { return NSMinXEdge; }
- (NSWindow *)parentWindow { return self.itsWindow; }
- (NSView *)contentView { return self.itsContent; }
- (void)open {
    if (self.itsState != NSDrawerClosedState) return;
    self.openings++; self.itsState = NSDrawerOpeningState; Post(NSDrawerWillOpenNotification, self);
    [self performSelector:@selector(step) withObject:nil afterDelay:0.01];
    [self performSelector:@selector(finish) withObject:nil afterDelay:self.openingTime ?: 0.3];
}
- (void)step {
    [self.itsContent.window setFrameOrigin:NSMakePoint(-30, 9)];
    Post(NSWindowDidMoveNotification, self.itsContent.window);
}
- (void)finish { self.itsState = NSDrawerOpenState; Post(NSDrawerDidOpenNotification, self); if (self.itsContent.window.alphaValue > 0) self.seen = YES; }
- (void)close {
    if (self.itsState != NSDrawerOpenState) return;
    self.itsState = NSDrawerClosingState; Post(NSDrawerWillCloseNotification, self);
    [self performSelector:@selector(finishClosing) withObject:nil afterDelay:0.3];
}
- (void)finishClosing { self.itsState = NSDrawerClosedState; Post(NSDrawerDidCloseNotification, self); }
- (void)toggle:(id)sender { self.itsState == NSDrawerOpenState ? [self close] : [self open]; }
@end

// The command of the Preview, and the side the single window tells.
@interface Panes : NSObject
@property BOOL showsAnnotations;
@end
@implementation Panes
@end
@interface MyPDFKitView : NSObject { @public NSDrawer *_drawer; NSSearchField *_searchField; BOOL focusDrawerSearchWhenOpen; }
@property (readonly) Panes *drawerPanes;
@property NSUInteger focused;
// The part of a split Preview that has the search field.
@property (weak) MyPDFKitView *searchOwner;
@end
@implementation MyPDFKitView
- (void)didUnlock {}
- (MyPDFKitView *)drawerSearchOwner { return self.searchOwner ?: self; }
- (void)observePreviewDrawerFind {}
- (void)attachDrawerFindFieldEditor {}
- (void)focusSearchField:(NSSearchField *)field { self.focused++; }
COMMAND
SEARCH
@end
@interface Divider : NSObject
@property BOOL previewFolded;
@end
@implementation Divider
- (BOOL)isFolded:(BOOL)source { return !source && self.previewFolded; }
@end
@interface PreviewParts : NSObject
@property NSSplitView *pdfKitSplitView;
@end
@implementation PreviewParts
@end
@interface Owner : NSObject
@property PreviewParts *pdfKitWindow;
@property Divider *fullSplitDivider;
@end
@implementation Owner
@end
@interface SingleWindow : NSObject
@property Owner *myDocument;
@end
@implementation SingleWindow
SIDES
@end

static int failures;
static void Check(BOOL ok, NSString *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String); if (!ok) failures++; }
static void Run(NSTimeInterval time) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:time]]; }
static void Replace(Class cls, SEL name, id block) { method_setImplementation(class_getClassMethod(cls, name), imp_implementationWithBlock(block)); }
// Not on its way out either, which lasts longer than some of the waits.
static BOOL Out(Drawer *drawer) { return !TSDrawerIsSentAway(drawer) && drawer.itsState == NSDrawerOpenState && drawer.contentView.window.alphaValue == 1; }

@interface KeyView : NSView
@end
@implementation KeyView
- (BOOL)acceptsFirstResponder { return YES; }
@end
// Where the slide has come to: nothing is drawn here.
static CALayer *midway;
static CABasicAnimation *Slide(Drawer *drawer) { return (CABasicAnimation *)[drawer.contentView.window.contentView.superview.layer animationForKey:@"TSDrawerSlide"]; }
static BOOL Looks(id follower) { return [[follower valueForKey:@"_timer"] isValid]; }

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    Replace(NSEvent.class, @selector(mouseLocation), ^(id self) { return pointer; });
    Replace(NSEvent.class, @selector(pressedMouseButtons), ^(id self) { return buttons; });
    Replace(NSWindow.class, @selector(windowNumberAtPoint:belowWindowWithWindowNumber:), ^(id self, NSPoint point, NSInteger below) { return underPointer; });
    method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(isActive)), imp_implementationWithBlock(^BOOL(id self) { return active; }));
    method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion)), imp_implementationWithBlock(^BOOL(id self) { return still; }));
    IMP presentation = method_getImplementation(class_getInstanceMethod(CALayer.class, @selector(presentationLayer)));
    method_setImplementation(class_getInstanceMethod(CALayer.class, @selector(presentationLayer)), imp_implementationWithBlock(^id(CALayer *self) { return midway ?: ((id (*)(id, SEL))presentation)(self, @selector(presentationLayer)); }));
    NSRect screen = NSScreen.screens.firstObject.frame;
    for (NSNumber *edge in @[!strcmp(argv[1], "right") ? @(NSMaxXEdge) : @(NSMinXEdge)]) {
        BOOL right = edge.integerValue == NSMaxXEdge;
        NSString *(^say)(NSString *) = ^(NSString *text) { return [(right ? @"right: " : @"left: ") stringByAppendingString:text]; };
        Window *window = [[Window alloc] initWithContentRect:screen styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        window.side = edge.integerValue;
        [window setFrame:screen display:NO];
        window.windowed = YES;
        TSDocumentWindowPrepare(window);
        window.windowed = NO;
        TSDrawerAtScreenEdgeInstall();
        Child *drawerWindow = [[Child alloc] initWithContentRect:NSMakeRect(0, 0, 200, 700) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
        drawerWindow.releasedWhenClosed = NO;
        Drawer *drawer = [[Drawer alloc] initWithContentSize:NSMakeSize(184, 700) preferredEdge:NSMinXEdge];
        drawer.itsWindow = window;
        drawer.itsContent = [[NSView alloc] initWithFrame:NSMakeRect(8, 7, 184, 686)];
        [drawerWindow.contentView addSubview:drawer.itsContent];
        [window addChildWindow:drawerWindow ordered:NSWindowBelow];
        window.itsDrawers = @[drawer];
        underPointer = window.windowNumber;
        CGFloat y = NSMidY(screen);
        NSPoint page = NSMakePoint(NSMidX(screen), y), atEdge = NSMakePoint(right ? NSMaxX(screen) - 1 : 1, y), far = NSMakePoint(right ? 1 : NSMaxX(screen) - 1, y);
        NSPoint inDrawer = NSMakePoint(right ? NSMaxX(screen) - 100 : 100, y);
        pointer = page;
        Post(NSWindowDidEnterFullScreenNotification, window);
        NSTrackingArea *area = window.contentView.trackingAreas.lastObject;
        __block id follower = area.owner;
        void (^go)(NSPoint) = ^(NSPoint point) { pointer = point; [follower mouseMoved:NSApp.currentEvent]; };
        void (^away)(void) = ^{ go(page); Run(1.0); };

        [defaults setBool:NO forKey:DrawerAtScreenEdgeKey];
        go(atEdge); Run(0.7);
        Check(drawer.openings == 0, say(@"without the setting the drawer stays in"));
        away();
        [defaults setBool:YES forKey:DrawerAtScreenEdgeKey];
        go(atEdge); Run(0.05); go(page); Run(0.4);
        Check(drawer.openings == 0, say(@"a pointer that only passes the edge does not bring the drawer out"));
        go(far); Run(0.6);
        Check(drawer.openings == 0, say(@"the other edge does not either"));
        go(NSMakePoint(atEdge.x, NSMinY(screen) + 5)); Run(0.6);
        Check(drawer.openings == 0, say(@"nor the lower corner"));
        go(NSMakePoint(atEdge.x, NSMaxY(screen) - 5)); Run(0.6);
        Check(drawer.openings == 0, say(@"nor the corner under the menu bar and the toolbar"));
        go(page);
        buttons = 1; go(atEdge); Run(0.4); buttons = 0; Run(0.6);
        Check(drawer.openings == 0, say(@"nor a drag that ends at the edge"));
        go(page);
        window.folded = YES; go(atEdge); Run(0.6); window.folded = NO; away();
        Check(drawer.openings == 0, say(@"nor the edge while the Preview is folded away"));
        NSRect half = screen; half.size.width /= 2; if (!right) half.origin.x += 0;
        [window setFrame:half display:NO];
        go(NSMakePoint(right ? NSMaxX(half) - 1 : NSMinX(half) + 1, y)); Run(0.6);
        Check(drawer.openings == 0, say(@"nor a window that shares the screen with another app"));
        [window setFrame:screen display:NO]; away();

        go(atEdge); Run(0.22);
        Check(drawer.itsState == NSDrawerOpeningState && drawerWindow.alphaValue == 1, say(@"it is seen soon, while AppKit still opens it"));
        Run(0.5);
        Check(Out(drawer), say(@"a pointer resting at the edge brings the drawer out"));
        Check((right ? NSMaxX(drawerWindow.frame) == NSMaxX(screen) : NSMinX(drawerWindow.frame) == NSMinX(screen)), say(@"on the side of the Preview, whatever side AppKit chose"));
        Check(TSDrawerChosenState(drawer) == NSDrawerClosedState, say(@"it does not count as opened by the user"));
        go(inDrawer); Run(0.5);
        Check(Out(drawer), say(@"it stays while the pointer is in it"));
        NSTextView *editor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
        [drawer.itsContent addSubview:editor]; [drawerWindow makeFirstResponder:editor]; drawerWindow.key = YES;
        go(page); Run(0.5);
        Check(Out(drawer), say(@"and while its search field is edited"));
        NSTextView *elsewhere = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
        [drawerWindow.contentView addSubview:elsewhere]; [drawerWindow makeFirstResponder:elsewhere]; Run(0.9);
        Check(drawer.itsState == NSDrawerClosedState, say(@"but not while the source is edited, which its window tells as well"));
        drawerWindow.key = NO; go(atEdge); Run(0.7); go(inDrawer); Run(0.1); buttons = 1; go(page); Run(0.5);
        Check(Out(drawer), say(@"and while a button is held, as when it is resized"));
        buttons = 0; Run(1.0);
        Check(drawer.itsState == NSDrawerClosedState, say(@"it goes in once the pointer has left it"));

        // Longer than AppKit takes, so that a busy computer does not decide the outcome.
        drawer.openingTime = 1.2;
        drawer.seen = NO; NSUInteger before = drawer.openings;
        go(atEdge); Run(0.25); go(page); Run(0.6);
        Check(drawer.itsState == NSDrawerOpeningState && drawerWindow.alphaValue == 0, say(@"it is hidden again when the pointer leaves while it opens"));
        Run(1.4);
        Check(drawer.openings == before + 1 && !drawer.seen && drawer.itsState == NSDrawerClosedState, say(@"and then goes in"));
        before = drawer.openings;
        go(atEdge); Run(0.25); go(page); Run(0.6);
        Check(drawerWindow.alphaValue == 0, say(@"hidden once more"));
        go(atEdge); Run(0.15);
        Check(drawer.itsState == NSDrawerOpeningState && drawerWindow.alphaValue == 1, say(@"it is seen again when the pointer turns back"));
        Run(1.2);
        Check(Out(drawer) && drawer.openings == before + 1, say(@"and stays"));
        drawer.openingTime = 0;
        before = drawer.openings; [drawer close]; Run(0.8);
        Check(drawer.itsState == NSDrawerClosedState && drawer.openings == before, say(@"closed by the command after that it does not come back either"));
        away(); go(atEdge); Run(0.7);
        go(page); Run(0.55);
        Check(drawer.itsState == NSDrawerClosingState, say(@"the pointer comes back while the drawer goes in"));
        go(atEdge); Run(0.9);
        Check(Out(drawer), say(@"then it comes out again"));
        away();

        go(atEdge); Run(0.7); active = NO; Run(0.9);
        Check(drawer.itsState == NSDrawerClosedState, say(@"it goes in when another app comes to the front"));
        active = YES; away();
        go(atEdge); Run(0.7); [defaults setBool:NO forKey:DrawerAtScreenEdgeKey]; Run(0.9);
        Check(drawer.itsState == NSDrawerClosedState, say(@"it goes in when the setting is turned off"));
        [defaults setBool:YES forKey:DrawerAtScreenEdgeKey]; away();

        go(atEdge); Run(0.7);
        MyPDFKitView *view = [MyPDFKitView new]; view->_drawer = drawer; view->_searchField = [NSSearchField new];
        [NSNotificationCenter.defaultCenter addObserver:view selector:@selector(previewDrawerDidOpen:) name:NSDrawerDidOpenNotification object:drawer];
        [view toggleDrawer:nil];
        Check(drawer.itsState == NSDrawerOpenState, say(@"the command keeps it open"));
        Check(TSDrawerChosenState(drawer) == NSDrawerOpenState, say(@"then it counts as opened by the user"));
        go(page); Run(0.6);
        Check(Out(drawer), say(@"kept open it stays when the pointer leaves"));
        Check(!TSDrawerKeepOpen(drawer), say(@"the next command closes it"));
        go(atEdge); before = drawer.openings; [view toggleDrawer:nil]; Run(1.0);
        Check(drawer.itsState == NSDrawerClosedState && drawer.openings == before, say(@"closed by the command it does not come back while the pointer stays at the edge"));
        go(page); go(atEdge); Run(0.7);
        Check(Out(drawer), say(@"it comes out again once the pointer has left the edge"));
        go(page); Run(0.55);
        Check(drawer.itsState == NSDrawerClosingState && TSDrawerKeepOpen(drawer), say(@"the command comes while the drawer goes in"));
        Run(0.8);
        Check(Out(drawer) && TSDrawerChosenState(drawer) == NSDrawerOpenState, say(@"then it opens and stays"));
        [drawer close]; Run(0.5);

        // Twice in a row, and while it opens.
        still = NO;
        [view toggleDrawer:nil]; Run(0.1); [view toggleDrawer:nil]; Run(1.2);
        Check(drawer.itsState == NSDrawerClosedState, say(@"the command closes a drawer that is still opening"));
        [view toggleDrawer:nil]; Run(0.5); [view toggleDrawer:nil]; Run(0.1);
        Check(drawer.itsState == NSDrawerOpenState && drawerWindow.alphaValue == 1, say(@"it is seen as it slides out"));
        [view toggleDrawer:nil]; Run(0.8);
        Check(Out(drawer), say(@"the command brings it back from there"));
        [view toggleDrawer:nil]; Run(0.9);
        Check(drawer.itsState == NSDrawerClosedState, say(@"and closes it"));
        go(atEdge); Run(0.7); go(page); Run(0.25); before = drawer.openings; go(atEdge); Run(0.6);
        Check(Out(drawer) && drawer.openings == before, say(@"back at the edge as it slides out, it turns back"));
        away();
        still = YES;
        [view toggleDrawer:nil]; Run(0.5); [view toggleDrawer:nil]; Run(0.03);
        Check(drawerWindow.alphaValue == 0, say(@"without motion it is gone at once"));
        still = NO; Run(0.6);

        // Asked for by a search, and the state it tells, on its way out.
        [view toggleDrawer:nil]; Run(0.6); [view toggleDrawer:nil]; Run(0.1);
        Check(Slide(drawer) != nil && TSDrawerChosenState(drawer) == NSDrawerClosedState, say(@"closed by the command it counts as closed at once"));
        Check(drawerWindow.ignoresMouseEvents, say(@"and clicks go to the pages"));
        Check([Slide(drawer).toValue doubleValue] == (right ? 200 : -200) && !Slide(drawer).removedOnCompletion, say(@"it slides past the edge it lies at, and does not come back before it is hidden"));
        midway = [CALayer layer]; [midway setValue:@(right ? 71 : -71) forKeyPath:@"transform.translation.x"];
        view.focused = 0; [view focusDrawerSearchField];
        Check([Slide(drawer).fromValue doubleValue] == (right ? 71 : -71), say(@"it turns back from where it has come to"));
        midway = nil; Run(0.9);
        Check(Out(drawer) && !drawerWindow.ignoresMouseEvents && view.focused == 1 && TSDrawerChosenState(drawer) == NSDrawerOpenState, say(@"a search in it brings it back, to stay"));
        [view toggleDrawer:nil]; Run(0.45);
        Check(drawer.itsState == NSDrawerClosingState, say(@"unseen, AppKit still closes it"));
        [view focusDrawerSearchField]; Run(0.9);
        Check(Out(drawer) && view.focused == 2, say(@"a search opens it again then too"));
        MyPDFKitView *other = [MyPDFKitView new]; other->_drawer = drawer; other.searchOwner = view;
        [view toggleDrawer:nil]; Run(0.45); [other focusDrawerSearchField]; [other toggleDrawer:nil]; Run(0.9);
        Check(drawer.itsState == NSDrawerClosedState, say(@"the command after that search leaves it closed"));
        [other toggleDrawer:nil]; Run(0.6);
        Check(Out(drawer) && view.focused == 2, say(@"and opens it next without its search field"));
        [view toggleDrawer:nil]; Run(0.45); [view toggleDrawer:nil]; Run(0.9);
        Check(Out(drawer), say(@"the command opens it again then as well"));
        [view toggleDrawer:nil]; Run(0.45); [view toggleDrawer:nil]; [view toggleDrawer:nil]; Run(0.9);
        Check(drawer.itsState == NSDrawerClosedState, say(@"two more commands then leave it closed"));
        Check(!drawerWindow.ignoresMouseEvents, say(@"closed it takes clicks again"));
        [view toggleDrawer:nil]; Run(0.6); [view toggleDrawer:nil]; Run(0.1);
        still = YES; [view toggleDrawer:nil]; Run(0.6);
        Check(Out(drawer) && Slide(drawer) == nil, say(@"brought back without motion it lies at its place"));
        [drawer close]; Run(0.5); still = NO;

        // The command comes when the drawer has opened, before the follower puts it away.
        drawer.openingTime = 1.0;
        away(); go(atEdge); Run(0.2); go(page);
        for (int i = 0; i < 200 && drawerWindow.alphaValue > 0; i++) Run(0.01);
        Check(drawer.itsState == NSDrawerOpeningState && drawerWindow.alphaValue == 0, say(@"hidden while it opens, once more"));
        __block BOOL kept = NO;
        id opened = [NSNotificationCenter.defaultCenter addObserverForName:NSDrawerDidOpenNotification object:drawer queue:nil usingBlock:^(NSNotification *n) { kept = TSDrawerKeepOpen(drawer); }];
        Run(1.4);
        [NSNotificationCenter.defaultCenter removeObserver:opened];
        Check(kept && Out(drawer), say(@"kept open right then it is seen"));
        drawer.openingTime = 0;
        [drawer close]; Run(0.5); away();

        KeyView *pages = [[KeyView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
        [window.contentView addSubview:pages];
        go(atEdge); Run(0.7); [window makeFirstResponder:nil]; window.madeKey = 0;
        TSDrawerGiveKeysTo(pages); Run(0.05);
        Check(window.firstResponder == pages && window.madeKey == 1, say(@"after a click in it the pages take the keys"));
        TSDrawerKeepOpen(drawer); [window makeFirstResponder:nil]; window.madeKey = 0;
        TSDrawerGiveKeysTo(pages); Run(0.05);
        Check(window.firstResponder != pages && window.madeKey == 0, say(@"but not when it is kept open"));
        [drawer close]; Run(0.5); away();

        TSDrawerSetFollowsPointer(drawer, YES);
        [view toggleDrawer:nil]; Run(0.8);
        Check(Out(drawer) && TSDrawerChosenState(drawer) == NSDrawerOpenState, say(@"a drawer that never came out opens with the command, and stays"));
        [drawer close]; Run(0.5); away();

        go(atEdge); Run(0.04);
        Check(Looks(follower), say(@"it looks at the pointer at the edge"));
        [defaults setBool:NO forKey:DrawerAtScreenEdgeKey]; Run(0.1);
        Check(!Looks(follower), say(@"but not once the setting is turned off"));
        [defaults setBool:YES forKey:DrawerAtScreenEdgeKey]; away();
        go(atEdge); Run(0.7); go(inDrawer);
        Post(NSWindowWillCloseNotification, window);
        Check(!Looks(follower), say(@"nor when the window closes"));
        Run(0.9);
        Check(drawer.itsState == NSDrawerClosedState, say(@"where the drawer goes in"));
        away();

        Post(NSWindowWillExitFullScreenNotification, window);
        Check(window.contentView.trackingAreas.count == 0 || ![window.contentView.trackingAreas containsObject:area], say(@"nothing follows the pointer on the way out"));
        TSDocumentWindowDidFailToExitFullScreen(window);
        area = window.contentView.trackingAreas.lastObject;
        follower = area.owner;
        go(atEdge); Run(0.7);
        Check(Out(drawer), say(@"it comes out again when the window stayed in full screen after all"));
        Post(NSWindowWillExitFullScreenNotification, window); Run(0.5);
        Check(drawer.itsState == NSDrawerClosedState, say(@"it goes in when the window leaves full screen"));
        Post(NSWindowDidEnterFullScreenNotification, window); area = window.contentView.trackingAreas.lastObject; follower = area.owner;
        away(); drawer.openingTime = 0.6; go(atEdge); Run(0.2);
        Check(drawer.itsState == NSDrawerOpeningState, say(@"it opens as the window leaves full screen"));
        __block CGFloat alpha = 1;
        opened = [NSNotificationCenter.defaultCenter addObserverForName:NSDrawerDidOpenNotification object:drawer queue:nil usingBlock:^(NSNotification *n) { alpha = drawerWindow.alphaValue; }];
        Post(NSWindowWillExitFullScreenNotification, window); Run(1.2);
        [NSNotificationCenter.defaultCenter removeObserver:opened];
        Check(alpha == 0 && drawer.itsState == NSDrawerClosedState, say(@"then it goes in without being seen"));
        TSDocumentWindowDidFailToExitFullScreen(window);
        away(); [view toggleDrawer:nil]; Run(0.2); [view toggleDrawer:nil];
        Check(drawer.itsState == NSDrawerOpeningState, say(@"closed by the command while it opens"));
        Post(NSWindowWillExitFullScreenNotification, window); Run(1.2);
        Check(drawer.itsState == NSDrawerClosedState, say(@"it stays closed when the window leaves full screen right then"));
        TSDocumentWindowDidFailToExitFullScreen(window);
        [view toggleDrawer:nil]; Run(0.2); [view toggleDrawer:nil];
        Post(NSWindowWillExitFullScreenNotification, window); window.windowed = YES; [view toggleDrawer:nil]; Run(1.2);
        Check(Out(drawer), say(@"the command keeps it open once the window has left"));
        window.windowed = NO; [drawer close]; Run(0.5);
        drawer.openingTime = 0;
        window.windowed = YES; Post(NSWindowDidExitFullScreenNotification, window);
        Check(![window.contentView.trackingAreas containsObject:area], say(@"nothing follows the pointer afterwards"));
        Check(!window.isVisible, say(@"nothing is shown on screen"));
        [window removeChildWindow:drawerWindow];
        window.itsDrawers = @[];
    }
    SingleWindow *single = [SingleWindow new];
    single.myDocument = [Owner new];
    single.myDocument.pdfKitWindow = [PreviewParts new];
    single.myDocument.fullSplitDivider = [Divider new];
    NSSplitView *both = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)], *parts = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 50, 100)];
    NSView *text = [NSView new], *preview = [NSView new];
    [preview addSubview:parts]; single.myDocument.pdfKitWindow.pdfKitSplitView = parts;
    both.subviews = @[text, preview];
    Check(single.fullScreenDrawerEdge == NSMaxXEdge, @"in the single window the drawer lies on the right with the Preview there");
    both.subviews = @[preview, text];
    Check(single.fullScreenDrawerEdge == NSMinXEdge, @"and on the left with the Preview there");
    Check(single.showsPreviewOfDrawer, @"the Preview is shown");
    single.myDocument.fullSplitDivider.previewFolded = YES;
    Check(!single.showsPreviewOfDrawer, @"and not when it is folded away");
    if (failures) { printf("%d failed\n", failures); return 1; }
    printf("PASS: in full screen the drawer follows the pointer at the edge of the screen\n");
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='texshop-drawer-edge-') as tmp:
    tmp = Path(tmp)
    (tmp / 'test.m').write_text(program.replace('COMMAND', command).replace('SEARCH', search).replace('SIDES', sides), encoding='utf-8')
    (tmp / 'TSDrawerAtScreenEdge.m').write_text(source, encoding='utf-8')
    (tmp / 'TSDocumentWindowGlass.m').write_text(glass, encoding='utf-8')
    (tmp / 'TSDrawerPlace.h').write_text(place, encoding='utf-8')
    # A header looks beside itself first.
    for header in ('TSDrawerAtScreenEdge.h', 'TSDocumentWindowGlass.h'):
        (tmp / header).write_text(source_file(root, header).read_text(), encoding='utf-8')
    built = subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'QuartzCore',
                            '-I', str(tmp), '-I', str(root / 'Tests'), *include_args(root), str(tmp / 'test.m'), str(tmp / 'TSDrawerAtScreenEdge.m'),
                            str(tmp / 'TSDocumentWindowGlass.m'), '-o', str(tmp / 'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    # The waits add up: both sides at the same time, each with a home of its own.
    runs = []
    for side in ('right', 'left'):
        home = tmp / side
        (home / 'Library/Preferences').mkdir(parents=True)
        env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(home))
        runs.append(subprocess.Popen([str(tmp / 'test'), side], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env))
    ended = [(run, *run.communicate(timeout=120)) for run in runs]
    # The side that failed decides.
    result = subprocess.CompletedProcess('test', next((run.returncode for run, _, _ in ended if run.returncode), 0),
                                         ''.join(out for _, out, _ in ended), ''.join(err for _, _, err in ended))
    print(result.stdout, end='')
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        print(result.stderr[-3000:])
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit('FAIL')
