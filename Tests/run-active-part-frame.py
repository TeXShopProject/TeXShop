#!/usr/bin/env python3
"""Check which part of a document's windows has the line along it (#89).

Compiles the production TSActivePartLine class, TSShowActivePartLines and
-[TSPreviewWindow showActivePart]/showActivePartOfPreview, -[TSDocument setTextView:],
-[TSDocument fullSplitKeyboardMovedTo:] and -[TSDocument showActivePart], and
-[TSFullSplitWindow makeFirstResponder:], with a stand-in document, Preview window and
windows that claim to be key. Nothing is shown on screen and no user settings are read.

A window with a split part has the line along the part that last had the keyboard, while
the window is key:
- a separate source window, split: the part being typed in;
- the single window, when the source or the Preview is split: any of its three or four
  parts, an unsplit side included; the line stays on the last part while the keyboard is
  outside the parts; a side folded away has none and does not count as split.

The line lies exactly along the area of its part that can be seen: below the title bar, the
toolbar and the band of the Preview side, and inside the window, so that all four sides show.
It follows the part at once, without waiting for a layout pass: in a source window and in a
window like the Preview window (the split view 2 points below its bottom edge), with the parts
one above the other, either part in use, the divider dragged (the Preview parts post no frame
changes then), the window resized, the parts side by side below the toolbar and back, the
toolbar hidden, the band of the annotation toolbar over the Preview side, and a split view
that reaches past the side that holds it and clips it.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args
from mutation_outcome import broken, replace_counted, require_failed_check

MUTATIONS = ['preview-split-only', 'no-side-record', 'folded-side-counts', 'no-source-lines',
             'no-first-responder-hook', 'no-text-view-hook', 'keyboard-in-field-clears',
             'preview-constraints', 'frame-not-followed', 'under-toolbar', 'past-holder',
             'no-split-resize-hook', 'no-band-hook', 'not-above-subviews', 'no-toolbar-hook']
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=MUTATIONS)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
preview_source = (root/'Sources/Windows/TSPreviewWindow.m').read_text()
document_source = (root/'Sources/Document/TSDocument.m').read_text()
window_source = (root/'Sources/Windows/TSFullSplitWindow.m').read_text()
glass = root/'Sources/Windows/TSDocumentWindowGlass.m'

fragments = []
def span(source, first, last):
    start = source.index(first); end = source.index(last, start) + len(last)
    fragment = source[start:end]
    fragments.append(('statements:' + first, source, fragment))
    return fragment
def method(source, signature):
    fragment = production_method(source, signature)
    fragments.append(('method:' + signature, source, fragment))
    return fragment

line_class = span(preview_source, '@interface TSActivePartLine : NSView', '''    [self stopWatchingWindow];
}

@end''')
line_functions = span(preview_source, "// The line along a part, put on top of the part's own subviews.", '''            TSActivePartLineInView(part, owner).shown = shown;
    }
}''')
preview_show = method(preview_source, '- (void)showActivePart\n{')
preview_show_own = method(preview_source, '- (void)showActivePartOfPreview\n{')
set_text_view = method(document_source, '- (void) setTextView: (id)aView')
moved_to = method(document_source, '- (void) fullSplitKeyboardMovedTo: (NSResponder *)responder')
document_show = method(document_source, '- (void) showActivePart\n{')
# The window's own method: a commented-out older copy follows it in the file.
first_responder = span(window_source, '- (BOOL)makeFirstResponder:(NSResponder *)aResponder', '''        [self.myDocument setTextView:aResponder];
    }
    return result;
}''')

# The line follows every change of the parts: these call it (checked here by their text).
def require_in_method(source, signature, text):
    body = production_method(source, signature)
    assert text in body, f'{signature} must contain {text!r}'
require_in_method(document_source, '- (void) splitSourceSideBySide: (BOOL)vertical', '[self showActivePart];')
require_in_method(document_source, '- (void) sourceSplitPartFolded: (NSView *)part lengthsBefore: (NSArray<NSNumber *> *)lengths', '[self showActivePart];')
require_in_method(document_source, '- (void) doSeparateWindows: (id)sender;', '[self showActivePart];')
require_in_method(document_source, '- (void) restoreFullSplitDivider', '[weakSelf showActivePart];')
assert document_source.count('''            // The parts of both sides now count together.
            [self fullSplitKeyboardMovedTo: fullSplitWindow.firstResponder];
            [self showActivePart];''') == 1, 'Entering the single window shows the line'

def mutate(text, old, new):
    return replace_counted(text, old, new, args.mutation)
if args.mutation == 'preview-split-only':
    document_show = mutate(document_show, 'BOOL split = (sourceShown && windowIsSplit) || (previewShown && preview.windowIsSplit);', 'BOOL split = previewShown && preview.windowIsSplit;')
elif args.mutation == 'no-side-record':
    moved_to = mutate(moved_to, '        self.fullSplitKeyboardInPreview = YES;', '        ;')
elif args.mutation == 'folded-side-counts':
    document_show = mutate(document_show, 'BOOL sourceShown = ! [self.fullSplitDivider isFolded: YES], previewShown = ! [self.fullSplitDivider isFolded: NO];', 'BOOL sourceShown = YES, previewShown = YES;')
elif args.mutation == 'no-source-lines':
    document_show = mutate(document_show, '        TSShowActivePartLines(sourceParts, sourceActive, windowIsSplit, self);\n', '')
elif args.mutation == 'no-first-responder-hook':
    first_responder = mutate(first_responder, '        [self.myDocument fullSplitKeyboardMovedTo: aResponder];', '        ;')
elif args.mutation == 'no-text-view-hook':
    set_text_view = mutate(set_text_view, '	[self showActivePart];\n', '')
elif args.mutation == 'preview-constraints':
    # The line held by constraints to the part, below its safe area, as before.
    line_functions = mutate(line_functions, '''        [view addSubview: line positioned: NSWindowAbove relativeTo: nil];
    } else if''', '''        if ([view isKindOfClass: [NSScrollView class]]) {
            [view addSubview: line positioned: NSWindowAbove relativeTo: nil];
        } else {
            line.translatesAutoresizingMaskIntoConstraints = NO;
            line.constrained = YES;
            [view addSubview: line positioned: NSWindowAbove relativeTo: nil];
            [NSLayoutConstraint activateConstraints: @[
                [line.leadingAnchor constraintEqualToAnchor: view.leadingAnchor],
                [line.trailingAnchor constraintEqualToAnchor: view.trailingAnchor],
                [line.topAnchor constraintEqualToAnchor: view.safeAreaLayoutGuide.topAnchor],
                [line.bottomAnchor constraintEqualToAnchor: view.bottomAnchor]]];
        }
    } else if''')
    line_class = mutate(line_class, '''@property (weak) id<TSActivePartLineOwner> owner;''', '''@property (weak) id<TSActivePartLineOwner> owner;
@property BOOL constrained;''')
    line_class = mutate(line_class, '''    if (part == nil)
        return;
    NSRect frame = NSZeroRect;''', '''    if (part == nil || self.constrained)
        return;
    NSRect frame = NSZeroRect;''')
elif args.mutation == 'under-toolbar':
    line_class = mutate(line_class, 'frame = TSDocumentWindowRectBelowToolbar(part, part.visibleRect);', 'frame = part.visibleRect;')
elif args.mutation == 'past-holder':
    line_class = mutate(line_class, 'frame = TSDocumentWindowRectBelowToolbar(part, part.visibleRect);', 'frame = TSDocumentWindowRectBelowToolbar(part, part.bounds);')
elif args.mutation == 'no-split-resize-hook':
    line_class = mutate(line_class, '''        [center addObserver: self selector: @selector(partChanged:) name: NSSplitViewDidResizeSubviewsNotification object: part.superview];''', '        ;')
elif args.mutation == 'no-band-hook':
    line_class = mutate(line_class, '''    [center addObserver: self selector: @selector(bandChanged:) name: TSDocumentWindowBandDidChangeNotification object: self.window];''', '')
elif args.mutation == 'no-toolbar-hook':
    line_class = mutate(line_class, '''    if (context == TSActivePartLineLayoutRectContext)
        [self placeInPart];''', '''    if (context == TSActivePartLineLayoutRectContext)
        ;''')
elif args.mutation == 'not-above-subviews':
    line_functions = mutate(line_functions, '''    } else if (view.subviews.lastObject != line)
        [view addSubview: line positioned: NSWindowAbove relativeTo: nil];''', '    }')
elif args.mutation == 'frame-not-followed':
    line_class = mutate(line_class, '''- (void)partChanged:(NSNotification *)notification
{
    [self placeInPart];
}''', '''- (void)partChanged:(NSNotification *)notification
{
}''')
    line_class = mutate(line_class, '''    [super resizeWithOldSuperviewSize: oldSize];
    [self placeInPart];''', '''    [super resizeWithOldSuperviewSize: oldSize];''')
elif args.mutation == 'keyboard-in-field-clears':
    moved_to = mutate(moved_to, '''    else
        return;
    [self showActivePart];''', '''    else
        self.fullSplitKeyboardInPreview = NO;
    [self showActivePart];''')

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#import "TSDocumentWindowGlass.h"
#import "TSPreviewSplitDivider.h"

@protocol TSActivePartLineOwner <NSObject>
- (void)showActivePart;
@end
void TSShowActivePartLines(NSArray<NSView *> *parts, NSView *active, BOOL split, id<TSActivePartLineOwner> owner);

@class TSDocument;
@interface TSTextView : NSTextView @end
@implementation TSTextView @end

@interface KeyWindow : NSWindow
@property BOOL testKey;
@end
@implementation KeyWindow
- (BOOL)isKeyWindow { return self.testKey; }
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface TSFullSplitWindow : KeyWindow
@property (weak) TSDocument *myDocument;
@end

@interface TSFoldStandIn : NSObject
@property BOOL sourceFolded, previewFolded;
- (BOOL)isFolded:(BOOL)source;
@end
@implementation TSFoldStandIn
- (BOOL)isFolded:(BOOL)source { return source ? self.sourceFolded : self.previewFolded; }
@end

@interface TSPreviewWindow : NSObject <TSActivePartLineOwner>
@property (weak) TSDocument *myDocument;
@property (nonatomic) BOOL windowIsSplit;
@property (nonatomic, retain) PDFView *activeView;
@property (retain) PDFView *myPDFKitView, *myPDFKitView2;
@property (retain) NSView *pdfKitSplitView;
- (void)showActivePart;
- (void)showActivePartOfPreview;
@end

@interface MyPDFKitView : PDFView
@property (weak) TSPreviewWindow *previewWindow;
@end
@implementation MyPDFKitView
- (BOOL)acceptsFirstResponder { return YES; }
// As in MyPDFKitView: the part that gets the keyboard is the one the toolbar works with.
- (BOOL)becomeFirstResponder { self.previewWindow.activeView = self; return [super becomeFirstResponder]; }
@end

@interface TSStatusBarStandIn : NSObject
- (void)selectionDidChange;
@end
@implementation TSStatusBarStandIn
- (void)selectionDidChange {}
@end

@interface TSDocument : NSObject <TSActivePartLineOwner>
{
@public
    NSTextView *textView, *textView1, *textView2;
    BOOL windowIsSplit, useFullSplitWindow;
    TSFullSplitWindow *fullSplitWindow;
    NSSplitView *splitView;
    NSUInteger lastCursorLocation;
}
@property (retain) TSPreviewWindow *pdfKitWindow;
@property (retain) TSFoldStandIn *fullSplitDivider;
@property (retain) TSStatusBarStandIn *sourceStatusBar;
@property BOOL fullSplitKeyboardInPreview;
- (void)setTextView:(id)aView;
- (void)fullSplitKeyboardMovedTo:(NSResponder *)responder;
- (void)showActivePart;
@end

LINECLASS

LINEFUNCTIONS

@implementation TSPreviewWindow
- (void)setActiveView:(PDFView *)activeView { _activeView = activeView; [self showActivePart]; }
- (void)setWindowIsSplit:(BOOL)windowIsSplit { _windowIsSplit = windowIsSplit; [self showActivePart]; }
PREVIEWSHOW
PREVIEWOWNPARTS
@end

@implementation TSDocument
- (void)invalidateRestorableState {}
- (void)matchBracesForSelectionInTextView:(id)view {}
- (NSResponder *)fullSplitResponderFor:(NSResponder *)responder { return responder; }
SETTEXTVIEW
MOVEDTO
DOCUMENTSHOW
@end

@implementation TSFullSplitWindow
FIRSTRESPONDER
@end

static NSUInteger checks;
static void Check(BOOL ok, NSString *message) { checks++; if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); } }
static TSActivePartLine *Line(NSView *view) {
    for (NSView *subview in view.subviews) if ([subview isKindOfClass:[TSActivePartLine class]]) return (TSActivePartLine *)subview;
    return nil;
}
static NSArray<NSView *> *AllParts;
// The parts that show the line, by name.
static NSString *Lined(void) {
    NSMutableArray *names = [NSMutableArray array];
    for (NSView *part in AllParts) if (Line(part).shown && part.window != nil) [names addObject:part.identifier];
    return [names componentsJoinedByString:@","];
}
static void Expect(NSString *expected, NSString *message) {
    NSString *got = Lined();
    Check([got isEqualToString:expected], [NSString stringWithFormat:@"%@: expected [%@], got [%@]", message, expected, got]);
}

static NSScrollView *SourcePart(NSString *name, NSTextView **text) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    TSTextView *view = [[TSTextView alloc] initWithFrame:scroll.bounds];
    scroll.documentView = view; scroll.identifier = name;
    *text = view;
    return scroll;
}

// The line lies on the area of its part that can be seen, worked out here in the window's
// coordinates: inside every view that holds the part, below the title bar and the toolbar, and
// below the band of the pane that holds it (#89).
static CGFloat Band;           // the band of the pane in the test, if any
static NSView *BandPane;
static NSRect Expected(NSView *part) {
    NSRect seen = [part convertRect:part.bounds toView:nil];
    for (NSView *up = part.superview; up != nil; up = up.superview)
        seen = NSIntersectionRect(seen, [up convertRect:up.bounds toView:nil]);
    NSWindow *window = part.window;
    CGFloat top = NSMaxY(window.contentLayoutRect);
    if (BandPane != nil && [part isDescendantOf:BandPane])
        top -= Band;
    if (NSMaxY(seen) > top) seen.size.height = MAX(0, top - NSMinY(seen));
    if (NSIsEmptyRect(seen)) return NSZeroRect;
    return [part convertRect:seen fromView:nil];
}
static BOOL Near(NSRect a, NSRect b) {
    return fabs(NSMinX(a) - NSMinX(b)) < 0.5 && fabs(NSMinY(a) - NSMinY(b)) < 0.5 && fabs(NSMaxX(a) - NSMaxX(b)) < 0.5 && fabs(NSMaxY(a) - NSMaxY(b)) < 0.5;
}
typedef struct { KeyWindow *window; NSSplitView *split; NSScrollView *first, *second; } SourceWindow;
static SourceWindow MakeSourceWindow(void) {
    SourceWindow w;
    w.window = [[KeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 640)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    w.window.releasedWhenClosed = NO; w.window.testKey = YES; w.window.titlebarAppearsTransparent = YES;
    w.split = [[NSSplitView alloc] initWithFrame:w.window.contentView.bounds];
    w.split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [w.window.contentView addSubview:w.split];
    NSTextView *t;
    w.first = SourcePart(@"g1", &t); w.second = SourcePart(@"g2", &t);
    for (NSScrollView *v in @[w.first, w.second]) { v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; v.hasVerticalScroller = YES; [w.split addSubview:v]; }
    [w.split adjustSubviews]; [w.split setPosition:NSHeight(w.split.bounds) / 2 ofDividerAtIndex:0];
    [w.window layoutIfNeeded];
    return w;
}
static void Settle(SourceWindow w) { [w.window layoutIfNeeded]; [w.window.contentView layoutSubtreeIfNeeded]; [w.window displayIfNeeded]; }
static void CheckGeometry(SourceWindow w, SourceWindow control, NSString *when) {
    Settle(w); Settle(control);
    for (NSScrollView *part in @[w.first, w.second]) {
        TSActivePartLine *line = Line(part);
        Check(line != nil && Near(line.frame, Expected(part)), [NSString stringWithFormat:@"%@: the line of %@ lies on the part below the title bar: %@, part %@ (top inset %.1f)",
              when, part.identifier, NSStringFromRect(line.frame), NSStringFromRect(Expected(part)), part.safeAreaInsets.top]);
        Check(part.subviews.lastObject == line, [NSString stringWithFormat:@"%@: the line of %@ is above the part's own views", when, part.identifier]);
    }
    Check(fabs(NSHeight(w.first.frame) - NSHeight(control.first.frame)) < 0.5 && fabs(NSHeight(w.second.frame) - NSHeight(control.second.frame)) < 0.5
          && fabs(NSWidth(w.first.frame) - NSWidth(control.first.frame)) < 0.5,
          [NSString stringWithFormat:@"%@: the lines do not change the parts: %@ / %@, without lines %@ / %@", when,
           NSStringFromRect(w.first.frame), NSStringFromRect(w.second.frame), NSStringFromRect(control.first.frame), NSStringFromRect(control.second.frame)]);
}
@interface GeometryOwner : NSObject <TSActivePartLineOwner>
@property SourceWindow source;
@end
@implementation GeometryOwner
- (void)showActivePart { TSShowActivePartLines(@[self.source.first, self.source.second], self.source.first, YES, self); }
@end
static void SourceGeometry(void) {
    SourceWindow w = MakeSourceWindow(), control = MakeSourceWindow();
    GeometryOwner *owner = [GeometryOwner new]; owner.source = w;
    Check(w.first.safeAreaInsets.top > 10, [NSString stringWithFormat:@"The upper source part runs under the title bar (top inset %.1f)", w.first.safeAreaInsets.top]);
    [owner showActivePart];
    Check(Line(w.first).shown && !Line(w.second).shown, @"Geometry window: the line on the upper part");
    CheckGeometry(w, control, @"Split");
    for (int i = 0; i < 2; i++) { SourceWindow v = i ? control : w; [v.split setPosition:220 ofDividerAtIndex:0]; }
    CheckGeometry(w, control, @"Divider moved");
    for (int i = 0; i < 2; i++) { SourceWindow v = i ? control : w; [v.window setFrame:NSMakeRect(40, 40, 820, 700) display:NO]; }
    CheckGeometry(w, control, @"Window wider");
    for (int i = 0; i < 2; i++) { SourceWindow v = i ? control : w; [v.window setFrame:NSMakeRect(40, 40, 480, 560) display:NO]; }
    CheckGeometry(w, control, @"Window narrower");
    // Line numbers and the find bar come after the line; the line stays above them.
    for (int i = 0; i < 2; i++) { SourceWindow v = i ? control : w;
        NSRulerView *ruler = [[NSRulerView alloc] initWithScrollView:v.first orientation:NSVerticalRuler]; ruler.ruleThickness = 40;
        v.first.verticalRulerView = ruler; v.first.hasVerticalRuler = YES; v.first.rulersVisible = YES;
        v.first.findBarView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 30)]; v.first.findBarVisible = YES; [v.first tile];
    }
    CheckGeometry(w, control, @"Line numbers and find bar");
    [w.window close]; [control.window close];
}

// A window like the Preview window, or the Preview side of the single window: a toolbar, the
// content under it, the split view 2 points below the bottom edge as in the nib, and parts that
// lay out their own subviews.
@interface PreviewToolbar : NSObject <NSToolbarDelegate> @end
@implementation PreviewToolbar
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier]; item.label = @"Item";
    item.view = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 40, 28)]; return item;
}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
@end
static PDFDocument *PreviewDocument(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 612, 792);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    for (int i = 0; i < 3; i++) { CGContextBeginPage(context, &box); CGContextEndPage(context); }
    CGPDFContextClose(context); CGContextRelease(context); CGDataConsumerRelease(consumer);
    return [[PDFDocument alloc] initWithData:data];
}
@interface PreviewOwner : NSObject <TSActivePartLineOwner>
@property (retain) NSArray<NSView *> *parts;
@property (weak) NSView *active;
@end
@implementation PreviewOwner
- (void)showActivePart { TSShowActivePartLines(self.parts, self.active, YES, self); }
@end
static void CheckPreview(PreviewOwner *owner, NSString *when) {
    for (NSView *part in owner.parts) {
        TSActivePartLine *line = Line(part);
        NSRect expected = Expected(part), inWindow = [part convertRect:line.frame toView:nil];
        Check(line != nil && Near(line.frame, expected), [NSString stringWithFormat:@"%@: the line of %@ lies along the part that can be seen: %@ in the window, expected %@ (part %@, below %.1f)",
              when, part.identifier, NSStringFromRect(inWindow), NSStringFromRect([part convertRect:expected toView:nil]),
              NSStringFromRect([part convertRect:part.bounds toView:nil]), NSMaxY(part.window.contentLayoutRect)]);
        Check(part.subviews.lastObject == line, [NSString stringWithFormat:@"%@: the line of %@ is above the part's own views", when, part.identifier]);
        Check(line.shown == (part == owner.active), [NSString stringWithFormat:@"%@: only the part in use shows its line", when]);
    }
}
static void PreviewGeometry(BOOL single) {
    KeyWindow *window = [[KeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 760)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO; window.testKey = YES;
    PreviewToolbar *toolbarDelegate = [PreviewToolbar new];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"PreviewGeometry"]; toolbar.delegate = toolbarDelegate; window.toolbar = toolbar;
    NSView *content = window.contentView, *host = content;
    if (single) {
        // The Preview side of the single window, to the right of the source side.
        host = [[NSView alloc] initWithFrame:NSMakeRect(300, 0, 400, NSHeight(content.bounds))];
        host.autoresizingMask = NSViewMinXMargin | NSViewHeightSizable;
        [content addSubview:host];
    }
    NSRect splitFrame = single ? host.bounds : NSMakeRect(0, -2, NSWidth(host.bounds), NSHeight(host.bounds) + 2);
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:splitFrame];
    split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; split.dividerStyle = NSSplitViewDividerStyleThin;
    [host addSubview:split];
    PDFDocument *document = PreviewDocument();
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *name in @[@"upper", @"lower"]) {
        PDFView *part = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(split.bounds), 300)];
        part.identifier = name; part.autoresizesSubviews = NO; part.wantsLayer = YES; part.document = document;
        part.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [split addSubview:part]; [parts addObject:part];
    }
    [split adjustSubviews];
    [window layoutIfNeeded];
    PreviewOwner *owner = [PreviewOwner new]; owner.parts = parts; owner.active = parts[0];
    NSString *(^name)(NSString *) = ^(NSString *what) { return [NSString stringWithFormat:@"%@: %@", single ? @"Preview side of the single window" : @"Preview window", what]; };
    Check(((NSView *)parts[0]).safeAreaInsets.top > 10, name(@"the upper part runs under the toolbar"));
    [owner showActivePart];
    CheckPreview(owner, name(@"one above the other, upper part in use"));
    NSView *upper = parts[0];
    Check(NSMaxY([upper convertRect:Line(upper).frame toView:nil]) <= NSMaxY(window.contentLayoutRect) + 0.5, name(@"the line of the upper part stays below the toolbar"));
    owner.active = parts[1]; [owner showActivePart];
    CheckPreview(owner, name(@"lower part in use"));
    if (!single)
        Check(NSMinY([parts[1] convertRect:Line(parts[1]).frame toView:nil]) >= -0.5, name(@"the bottom side of the line is inside the window"));

    // The divider dragged: the parts post no frame changes while it is dragged (TSPreviewSplitDivider).
    for (NSView *part in parts) part.postsFrameChangedNotifications = NO;
    [split setPosition:200 ofDividerAtIndex:0];
    CheckPreview(owner, name(@"divider dragged, before the window is laid out"));
    for (NSView *part in parts) part.postsFrameChangedNotifications = YES;
    owner.active = parts[0]; [owner showActivePart];
    [split setPosition:60 ofDividerAtIndex:0];
    CheckPreview(owner, name(@"upper part lower than the toolbar band"));
    [split setPosition:380 ofDividerAtIndex:0];
    [window setFrame:NSMakeRect(40, 40, 900, 820) display:NO];
    CheckPreview(owner, name(@"window larger, before the window is laid out"));
    [window setFrame:NSMakeRect(40, 40, 620, 600) display:NO];
    CheckPreview(owner, name(@"window smaller"));

    // Side by side: in the Preview window the split view goes below the toolbar (placeSplitViewForToolbar).
    split.vertical = YES; [split adjustSubviews];
    CheckPreview(owner, name(@"side by side, before the split view is placed"));
    NSArray *placement = nil;
    if (!single) {
        split.translatesAutoresizingMaskIntoConstraints = NO;
        placement = @[[split.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor],
                      [split.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
                      [split.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
                      [split.bottomAnchor constraintEqualToAnchor:host.bottomAnchor constant:2]];
        [NSLayoutConstraint activateConstraints:placement];
        [host layoutSubtreeIfNeeded];
    }
    CheckPreview(owner, name(@"side by side below the toolbar, left part in use"));
    owner.active = parts[1]; [owner showActivePart];
    CheckPreview(owner, name(@"side by side, right part in use"));
    [window setFrame:NSMakeRect(40, 40, 760, 700) display:NO];
    [window layoutIfNeeded];
    CheckPreview(owner, name(@"side by side, window resized"));
    // Back to one above the other.
    if (placement) {
        [NSLayoutConstraint deactivateConstraints:placement];
        split.translatesAutoresizingMaskIntoConstraints = YES;
        split.frame = NSMakeRect(0, -2, NSWidth(host.bounds), NSHeight(host.bounds) + 2);
    }
    split.vertical = NO; [split adjustSubviews];
    CheckPreview(owner, name(@"one above the other again"));

    // The toolbar hidden and shown.
    toolbar.visible = NO;
    CheckPreview(owner, name(@"toolbar hidden"));
    toolbar.visible = YES;
    CheckPreview(owner, name(@"toolbar shown again"));

    // The band of the annotation toolbar over the Preview side.
    if (single) {
        owner.active = parts[0]; [owner showActivePart];
        BandPane = host; Band = 30;
        TSDocumentWindowSetPaneBand(host, Band);
        [window layoutIfNeeded];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        CheckPreview(owner, name(@"annotation toolbar band shown"));
        Band = 0;
        TSDocumentWindowSetPaneBand(host, 0);
        [window layoutIfNeeded];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        CheckPreview(owner, name(@"annotation toolbar band hidden"));
        BandPane = nil;
    }

    // A split view that reaches past the side that holds it and clips it: the line stays
    // inside the side.
    if (single) {
        NSRect side = host.frame;
        host.clipsToBounds = YES;
        host.frame = NSMakeRect(NSMinX(side), NSMinY(side), NSWidth(side) - 60, NSHeight(side));
        split.frame = NSMakeRect(0, 0, NSWidth(host.bounds) + 20, NSHeight(host.bounds));
        CheckPreview(owner, name(@"split view reaching past its side"));
        Check(NSMaxX([parts[0] convertRect:Line(parts[0]).frame toView:nil]) <= NSMaxX([host convertRect:host.bounds toView:nil]) + 0.5,
              name(@"the right side of the line is inside the side that holds the part"));
        host.frame = side; split.frame = host.bounds; host.clipsToBounds = NO;
        CheckPreview(owner, name(@"split view back in its side"));
    }

    // A view PDFKit puts in the part later goes below the line once the line is shown again.
    [parts[0] addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)]];
    [owner showActivePart];
    CheckPreview(owner, name(@"a view added to the part"));
    [window close];
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    TSDocument *doc = [TSDocument new];
    TSPreviewWindow *preview = [TSPreviewWindow new];
    preview.myDocument = doc; doc.pdfKitWindow = preview;
    NSTextView *t1, *t2;
    NSScrollView *s1 = SourcePart(@"s1", &t1), *s2 = SourcePart(@"s2", &t2);
    doc->textView1 = t1; doc->textView2 = t2; doc->textView = t1;
    MyPDFKitView *p1 = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)], *p2 = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    p1.identifier = @"p1"; p2.identifier = @"p2"; p1.previewWindow = preview; p2.previewWindow = preview;
    preview.myPDFKitView = p1; preview.myPDFKitView2 = p2; preview.activeView = p1;
    AllParts = @[s1, s2, p1, p2];
    NSSplitView *sourceSplit = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 600)];
    NSSplitView *previewSplit = [[NSSplitView alloc] initWithFrame:NSMakeRect(300, 0, 300, 600)];
    doc->splitView = sourceSplit; preview.pdfKitSplitView = previewSplit;
    [sourceSplit addSubview:s1]; [previewSplit addSubview:p1];

    // Separate windows.
    KeyWindow *sourceWindow = [[KeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 600) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    KeyWindow *previewWindow = [[KeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 600) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    sourceWindow.releasedWhenClosed = NO; previewWindow.releasedWhenClosed = NO;
    [sourceWindow.contentView addSubview:sourceSplit]; [previewWindow.contentView addSubview:previewSplit];
    sourceWindow.testKey = YES;
    [doc showActivePart];
    Expect(@"", @"Separate windows, nothing split");
    [sourceSplit addSubview:s2]; doc->windowIsSplit = YES; [doc showActivePart];
    Expect(@"s1", @"Separate source window split: the part being typed in");
    [doc setTextView:t2];
    Expect(@"s2", @"Typing in the other part of the split source moves the line");
    sourceWindow.testKey = NO; [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:sourceWindow];
    Expect(@"", @"The source window is not key: no line");
    sourceWindow.testKey = YES; [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidBecomeKeyNotification object:sourceWindow];
    Expect(@"s2", @"The source window becomes key again");
    Check(Line(s1) != nil && !Line(s1).shown, @"The other part has its line, hidden, so that it hears the window");
    Check(Line(s2).owner == doc, @"The document decides for the source parts");
    // The Preview window: split, it shows its own line; the source window's line stays in that window.
    sourceWindow.testKey = NO; previewWindow.testKey = YES;
    [previewSplit addSubview:p2]; preview.windowIsSplit = YES; preview.activeView = p2;
    Expect(@"p2", @"Separate Preview window split and key");
    preview.windowIsSplit = NO; [p2 removeFromSuperview]; preview.activeView = p1; [sourceSplit.subviews.lastObject removeFromSuperview];
    doc->windowIsSplit = NO; doc->textView = t1; previewWindow.testKey = NO; [doc showActivePart];
    Expect(@"", @"Nothing split again");

    // The single window: the source and the Preview side by side.
    TSFullSplitWindow *single = [[TSFullSplitWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 600) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    single.releasedWhenClosed = NO; single.myDocument = doc; single.testKey = YES;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)]; // a field outside the parts, as in the toolbar
    [single.contentView addSubview:sourceSplit]; [single.contentView addSubview:previewSplit]; [single.contentView addSubview:field];
    doc->useFullSplitWindow = YES; doc->fullSplitWindow = single; doc.fullSplitDivider = [TSFoldStandIn new];
    [single makeFirstResponder:t1];
    Expect(@"", @"Single window, nothing split");

    // Preview split, the keyboard in the source that is not split.
    [previewSplit addSubview:p2]; preview.windowIsSplit = YES;
    Expect(@"s1", @"Preview split, keyboard in the source: the line is on the source");
    [single makeFirstResponder:p2];
    Expect(@"p2", @"The keyboard into the lower Preview part");
    [single makeFirstResponder:p1];
    Expect(@"p1", @"The keyboard into the upper Preview part");
    [single makeFirstResponder:t1];
    Expect(@"s1", @"Back to the source: the line leaves the Preview");
    [single makeFirstResponder:field];
    Expect(@"s1", @"The keyboard in a field outside the parts: the line stays on the last part");
    [single makeFirstResponder:p2];
    [single makeFirstResponder:field];
    Expect(@"p2", @"Outside the parts after the Preview: the line stays on the Preview part");

    // Both split: four parts.
    [sourceSplit addSubview:s2]; doc->windowIsSplit = YES;
    [single makeFirstResponder:t2];
    Expect(@"s2", @"Both split: the lower source part");
    [single makeFirstResponder:p1];
    Expect(@"p1", @"Both split: the upper Preview part");

    // Source split, Preview not split.
    [single makeFirstResponder:t1];
    preview.windowIsSplit = NO; [p2 removeFromSuperview]; preview.activeView = p1;
    Expect(@"s1", @"Only the source split: the upper source part");
    [single makeFirstResponder:p1];
    Expect(@"p1", @"Only the source split: the Preview that is not split has the line");

    // A side folded away: it has no line and does not count as split.
    doc.fullSplitDivider.previewFolded = YES; [doc showActivePart];
    Expect(@"s1", @"Preview folded away: the line goes to the source part");
    [doc showActivePart];
    [sourceSplit.subviews.lastObject removeFromSuperview]; doc->windowIsSplit = NO; doc->textView = t1;
    [previewSplit addSubview:p2]; preview.windowIsSplit = YES;
    Expect(@"", @"Preview folded away and split, source not split: no line");
    doc.fullSplitDivider.previewFolded = NO; [doc showActivePart];
    Expect(@"p1", @"The Preview comes back: the line on its part again");
    doc.fullSplitDivider.sourceFolded = YES; [single makeFirstResponder:t1]; [doc showActivePart];
    Expect(@"p1", @"Source folded away: the line stays in the Preview");

    // Not key.
    doc.fullSplitDivider.sourceFolded = NO;
    single.testKey = NO; [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:single];
    Expect(@"", @"The single window is not key: no line");
    single.testKey = YES; [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidBecomeKeyNotification object:single];
    Check(Lined().length > 0, @"The single window becomes key again: the line is back");

    [sourceWindow close]; [previewWindow close]; [single close];
    SourceGeometry();
    PreviewGeometry(NO);
    PreviewGeometry(YES);
    printf("PASS: %lu checks\n", (unsigned long)checks);
    return 0;
}}
'''
for key, value in [('LINECLASS', line_class), ('LINEFUNCTIONS', line_functions), ('PREVIEWOWNPARTS', preview_show_own), ('PREVIEWSHOW', preview_show),
                   ('SETTEXTVIEW', set_text_view), ('MOVEDTO', moved_to), ('DOCUMENTSHOW', document_show), ('FIRSTRESPONDER', first_responder)]:
    assert program.count(key) == 1, key
    program = program.replace(key, value)
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    (temp/'test.m').write_text(program)
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wno-objc-property-no-attribute', '-Wno-deprecated-declarations', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'PDFKit', '-I', str(root/'Tests'),
                            *include_args(root), str(temp/'test.m'), str(glass), '-o', str(temp/'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    result = subprocess.run([str(temp/'test')], capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if args.mutation:
        print(output)
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line for line in output.splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first.strip()}')
    else:
        print(output)
        sys.exit(result.returncode)
