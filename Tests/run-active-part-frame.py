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
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args

MUTATIONS = ['preview-split-only', 'no-side-record', 'folded-side-counts', 'no-source-lines',
             'no-first-responder-hook', 'no-text-view-hook', 'keyboard-in-field-clears',
             'source-constraints', 'frame-not-followed', 'source-under-toolbar']
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=MUTATIONS)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
preview_source = (root/'Sources/Windows/TSPreviewWindow.m').read_text()
document_source = (root/'Sources/Document/TSDocument.m').read_text()
window_source = (root/'Sources/Windows/TSFullSplitWindow.m').read_text()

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

line_class = span(preview_source, '@interface TSActivePartLine : NSView', '''    [[NSNotificationCenter defaultCenter] removeObserver: self];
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
    assert text.count(old) == 1, old
    return text.replace(old, new)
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
    set_text_view = mutate(set_text_view, '	[self showActivePart];\n}', '}')
elif args.mutation == 'source-constraints':
    line_functions = mutate(line_functions, 'if ([view isKindOfClass: [NSScrollView class]]) {', 'if (NO) {')
elif args.mutation == 'frame-not-followed':
    line_class = mutate(line_class, '''- (void)partChanged:(NSNotification *)notification
{
    [self placeInPart];
}''', '''- (void)partChanged:(NSNotification *)notification
{
}''')
    line_class = mutate(line_class, '''    [super resizeWithOldSuperviewSize: oldSize];
    [self placeInPart];''', '''    [super resizeWithOldSuperviewSize: oldSize];''')
elif args.mutation == 'source-under-toolbar':
    line_class = mutate(line_class, 'CGFloat top = MIN(MAX(0, part.safeAreaInsets.top), NSHeight(frame));', 'CGFloat top = 0;')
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

// The line along a source part lies on the part below the title bar and the toolbar, follows its
// size, and does not change the sizes of the parts of the split view (#89).
static NSRect Expected(NSScrollView *part) {
    NSRect frame = part.bounds; CGFloat top = MIN(MAX(0, part.safeAreaInsets.top), NSHeight(frame));
    if (part.isFlipped) frame.origin.y += top;
    frame.size.height -= top;
    return frame;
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
        Check(line != nil && NSEqualRects(line.frame, Expected(part)), [NSString stringWithFormat:@"%@: the line of %@ lies on the part below the title bar: %@, part %@ (top inset %.1f)",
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

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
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
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wno-objc-property-no-attribute', '-framework', 'Cocoa', '-framework', 'PDFKit', '-I', str(root/'Tests'),
                    *include_args(root), str(temp/'test.m'), '-o', str(temp/'test')], check=True)
    result = subprocess.run([str(temp/'test')], capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if args.mutation:
        assert result.returncode != 0, 'mutation not detected: ' + args.mutation
        print('PASS: detected mutation ' + args.mutation + ': ' + output.splitlines()[-1])
    else:
        print(output)
        sys.exit(result.returncode)
