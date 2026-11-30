#!/usr/bin/env python3
"""Window > Swap Preview Views and Window > Split Window in the combined window (#83).

The combined window passes Swap Preview Views to the Preview window, which keeps the split of the
preview there as well: the split parts change places, and an unsplit preview changes between its two
views (#25, #60). It works only while the keyboard is on the side of the Preview, in a part or in a
field above them; while the source has the keyboard the item is dimmed and its shortcut does nothing.
Split Window, from the menu or its shortcuts, splits the side with the keyboard and is checked as that
side is split: the Preview with the orientation of the item (Split Window Vertically too), or else
the source. The production methods run unchanged in an off-screen window with stand-ins for the
document and the Preview window; what switching does to the parts is checked in
run-preview-switch-views.py. Nothing is shown on screen and no user settings are read.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

MUTATIONS = {
    'not-answered': ('combined', '- (void)switchSplitViews: (id)sender\n{\n',
                     '- (void)notSwitchSplitViews: (id)sender\n{\n'),
    'not-passed-on': ('combined', '    [self.myDocument.pdfKitWindow switchSplitViews: sender];\n', '    ;\n'),
    'always-parts': ('preview', '    if (self.windowIsSplit)\n', '    if (YES)\n'),
    # Swap Preview Views is enabled and works with the keyboard in the source too, as before.
    'swap-from-source': ('combined', '    if (! [self.myDocument fullSplitFocusIsInPreview])\n        return;\n', ''),
    'swap-enabled-in-source': ('combined', '        return [self.myDocument fullSplitFocusIsInPreview];', '        return YES;'),
    # Split Window always splits the source, as before.
    'split-always-source': ('combined', '    if ([self.myDocument fullSplitFocusIsInPreview])\n        [self.myDocument.pdfKitWindow splitPdfKitWindow: sender];\n    else\n', ''),
    'split-state-of-source': ('combined', '    if (item.action == @selector(splitWindow:) && [self.myDocument fullSplitFocusIsInPreview])\n        return [self.myDocument.pdfKitWindow validateMenuItem:item];\n', ''),
    # The menu state of Split Window and Use One Window comes from the document.
    'menu-state-not-asked': ('combined', '    if (item.action == @selector(splitWindow:) || item.action == @selector(doMove:))\n        return [self.myDocument validateMenuItem:item];\n', ''),
    # Which side has the keyboard.
    'focus-any-view': ('focus', '    if (! [focus isKindOfClass: [NSView class]])\n        return NO;\n', ''),
    'focus-parts-only': ('focus', '    if (previewSide == leftView || previewSide == rightView)\n        return [view isDescendantOf: previewSide];\n', ''),
    'focus-not-one-window': ('focus', '    if (! useFullSplitWindow || fullSplitWindow == nil)\n        return NO;\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
combined = source_file(root, 'TSFullSplitWindow.m').read_text(encoding='latin1')
preview = source_file(root, 'TSPreviewWindow.m').read_text(encoding='latin1')
document = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')

def fail(message):
    print('FAIL:', message, file=sys.stderr)
    sys.exit(1)

forward = production_method(combined, '- (void)switchSplitViews: (id)sender')
split = production_method(combined, '- (void)splitWindow: (id)sender')
validate = production_method(combined, '- (BOOL)validateMenuItem:(NSMenuItem *)item')
switch_views = production_method(preview, '- (void)switchViews\n')
switch_action = production_method(preview, '- (void)switchSplitViews: (id)sender')
focus = production_method(document, '- (BOOL) fullSplitFocusIsInPreview')
fragments = [('complete method:switchSplitViews: (combined)', combined, forward),
             ('complete method:splitWindow: (combined)', combined, split),
             ('complete method:validateMenuItem: (combined)', combined, validate),
             ('complete method:switchViews', preview, switch_views),
             ('complete method:fullSplitFocusIsInPreview', document, focus),
             ('complete method:switchSplitViews: (preview)', preview, switch_action)]
if '- (void)switchSplitViews: (id)sender;' not in source_file(root, 'TSFullSplitWindow.h').read_text(encoding='latin1'):
    fail('TSFullSplitWindow declares switchSplitViews:')
if '- (BOOL) fullSplitFocusIsInPreview;' not in source_file(root, 'TSDocument.h').read_text(encoding='utf-8'):
    fail('TSDocument declares fullSplitFocusIsInPreview')
document_validate = production_method(document, '- (BOOL)validateMenuItem:(NSMenuItem *)anItem')
if '    if (anItem.action == @selector(doMove:)) {\n        anItem.state = useFullSplitWindow ? NSControlStateValueOn : NSControlStateValueOff;\n        return useFullSplitWindow || [self canUseOneWindow];' not in document_validate:
    fail('the document checks Use One Window while it is on and enables it when the document can use one window')
do_move = production_method(document, '- (void) doMove: (id)sender;')
if '[sender isKindOfClass: [NSMenuItem class]] && useFullSplitWindow) {\n        [self doSeparateWindows: sender];' not in do_move:
    fail('Use One Window chosen again separates the windows')
for name in ('TSPreviewWindow.m', 'TSHTMLWindow.m'):
    v = production_method(source_file(root, name).read_text(encoding='latin1'), '- (BOOL)validateMenuItem:(NSMenuItem *)anItem')
    if 'action] == @selector(doMove:)' not in v.replace('anItem.action == @selector(doMove:)', 'action] == @selector(doMove:)') or 'validateMenuItem:anItem] : NO' not in v:
        fail(name + ' asks the document about Use One Window')
# The Preview window checks Split Window as the preview is split, which the combined window asks it.
preview_validate = production_method(preview, '- (BOOL)validateMenuItem:(NSMenuItem *)anItem')
if '\tif ([anItem action] == @selector(splitWindow:)) {\n\t\tif (self.windowIsSplit)\n\t\t\t[anItem setState:NSControlStateValueOn];' not in preview_validate:
    fail('the Preview window checks Split Window while the preview is split')
# The contextual menu of the Preview splits the Preview that was clicked, also when the source has the keyboard.
kit = source_file(root, 'MyPDFKitView.m').read_text(encoding='utf-8')
menu = production_method(kit, '- (NSMenu *)menuForEvent:(NSEvent *)theEvent')
if 'NSMenuItem *splitItem = [theMenu insertItemWithTitle: NSLocalizedString(@"Split Window", @"Split Window") action:@selector(splitWindow:)' not in menu \
        or '        if (self.myPDFWindow != nil)\n            splitItem.target = self.myPDFWindow;\n' not in menu:
    fail('Split Window in the contextual menu of the Preview goes to its Preview window')
split_preview = production_method(preview, '- (void) splitWindow: (id)sender')
if '[self splitPdfKitWindow: sender];' not in split_preview:
    fail('the Preview window splits the preview for Split Window')
for nib in sorted((root / 'Resources/Interfaces').glob('*.lproj/MainMenu.nib/designable.nib')):
    text = nib.read_text(encoding='utf-8')
    if 'doSeparateWindows:' in text or text.count('selector="doMove:"') != 1:
        fail(f'{nib.parent.parent.name}: Window has Use One Window and no Use Separate Windows')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
static int partSwitches, viewSwitches, forwards, previewSplits, sourceSplits;
static id lastSender, lastSplitSender;
@interface MyPDFKitView : NSView
@end
@implementation MyPDFKitView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)switchToOtherView { viewSwitches++; }
- (NSInteger)resizeOption { return 0; }
@end
@interface TSPreviewWindow : NSObject
@property BOOL windowIsSplit;
@property MyPDFKitView *myPDFKitView;
@property NSSplitView *pdfKitSplitView;
@end
@implementation TSPreviewWindow
- (void)switchSplitParts { partSwitches++; }
SWITCH_VIEWS
SWITCH_ACTION_COUNTED
// As TSPreviewWindow: Split Window splits the preview and is checked while it is split.
- (void)splitPdfKitWindow:(id)sender { previewSplits++; lastSplitSender = sender; self.windowIsSplit = ! self.windowIsSplit; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(splitWindow:)) { item.state = self.windowIsSplit ? NSControlStateValueOn : NSControlStateValueOff; return YES; }
    return YES;
}
@end
@interface TSDocument : NSObject
{
@public
    BOOL useFullSplitWindow;
    NSWindow *fullSplitWindow;
    NSSplitView *splitView;
    NSView *leftView, *rightView;
}
@property TSPreviewWindow *pdfKitWindow;
@property BOOL sourceSplit, oneWindow;
@end
@implementation TSDocument
FOCUS
// As TSDocument: Split Window splits the source and is checked while it is split, Use One Window while it is on.
- (void)splitWindow:(id)sender { sourceSplits++; lastSplitSender = sender; self.sourceSplit = ! self.sourceSplit; }
- (void)doMove:(id)sender {}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(splitWindow:)) { item.state = self.sourceSplit ? NSControlStateValueOn : NSControlStateValueOff; return YES; }
    if (item.action == @selector(doMove:)) { item.state = self.oneWindow ? NSControlStateValueOn : NSControlStateValueOff; return YES; }
    return NO;
}
- (BOOL)validateAnnotationBarItem:(NSMenuItem *)item { return YES; }
- (BOOL)validatePreviewLayoutItem:(NSMenuItem *)item { return YES; }
- (id)pdfKitView { return self.pdfKitWindow.myPDFKitView; }
@end
@interface TSFullSplitWindow : NSWindow
@property (weak) TSDocument *myDocument;
@end
@implementation TSFullSplitWindow
FORWARD
SPLIT
VALIDATE
@end
static int checks;
static void check(BOOL ok, NSString *message) { checks++; if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); } }
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        TSFullSplitWindow *w = [[TSFullSplitWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        NSSplitView *sides = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 1200, 600)];
        sides.vertical = YES;
        NSView *left = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 600)];
        NSView *right = [[NSView alloc] initWithFrame:NSMakeRect(600, 0, 600, 600)];
        [sides addSubview:left]; [sides addSubview:right];
        [w.contentView addSubview:sides];
        // The source on the left: its split view with the text.
        NSSplitView *source = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 30, 600, 570)];
        NSTextView *text = [[NSTextView alloc] initWithFrame:source.bounds];
        [source addSubview:text];
        [left addSubview:source];
        // A field below the source, outside its split view, as the status bar.
        NSTextField *sourceField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 22)];
        [left addSubview:sourceField];
        // The Preview on the right: its split view with the parts, and a field above them.
        NSSplitView *parts = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 600, 560)];
        MyPDFKitView *upper = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 600, 280)];
        MyPDFKitView *lower = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 280, 600, 280)];
        [parts addSubview:upper]; [parts addSubview:lower];
        [right addSubview:parts];
        NSTextField *previewField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 570, 200, 22)];
        [right addSubview:previewField];
        TSDocument *d = [TSDocument new];
        d->useFullSplitWindow = YES; d->fullSplitWindow = w; d->splitView = source;
        d->leftView = left; d->rightView = right;
        d.pdfKitWindow = [TSPreviewWindow new];
        d.pdfKitWindow.myPDFKitView = upper;
        d.pdfKitWindow.pdfKitSplitView = parts;
        w.myDocument = d;

        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Swap Preview Views" action:@selector(switchSplitViews:) keyEquivalent:@"2"];
        item.keyEquivalentModifierMask = NSEventModifierFlagOption;
        check([w respondsToSelector:@selector(switchSplitViews:)], @"the combined window answers Swap Preview Views");

        // The preview is split: the keyboard in the lower part, in the field above the parts, then in the source.
        d.pdfKitWindow.windowIsSplit = YES;
        [w makeFirstResponder:lower];
        check([w validateMenuItem:item], @"Swap Preview Views is enabled with the keyboard in a part of the Preview");
        check([lower tryToPerform:@selector(switchSplitViews:) with:item], @"Swap Preview Views reaches the window from the preview");
        check(forwards == 1 && lastSender == item && partSwitches == 1 && viewSwitches == 0, @"the split parts change places");
        check([w makeFirstResponder:previewField] && [w.firstResponder isKindOfClass:[NSText class]], @"a field editor has the keyboard above the parts");
        check([w validateMenuItem:item], @"Swap Preview Views is enabled with the keyboard in a field on the side of the Preview");
        [w makeFirstResponder:text];
        check(! [w validateMenuItem:item], @"Swap Preview Views is dimmed with the keyboard in the source");
        [text tryToPerform:@selector(switchSplitViews:) with:item];
        check(forwards == 1 && partSwitches == 1, @"its shortcut does nothing with the keyboard in the source");
        [w makeFirstResponder:sourceField];
        check(! [w validateMenuItem:item], @"Swap Preview Views is dimmed with the keyboard in a field on the side of the source");
        [w makeFirstResponder:nil];
        check(! [w validateMenuItem:item], @"and with the keyboard nowhere");

        // The preview is not split: the two views of the one part (#60).
        d.pdfKitWindow.windowIsSplit = NO;
        [lower removeFromSuperview];
        [w makeFirstResponder:upper];
        check([w validateMenuItem:item], @"Swap Preview Views is enabled in the unsplit preview");
        check([upper tryToPerform:@selector(switchSplitViews:) with:item], @"Swap Preview Views reaches the window from the unsplit preview");
        check(forwards == 2 && partSwitches == 1 && viewSwitches == 1, @"the unsplit preview changes to its other view");
        [upper tryToPerform:@selector(switchSplitViews:) with:item];
        check(forwards == 3 && viewSwitches == 2, @"and back");

        // Window > Split Window and Split Window Vertically split the side with the keyboard and are
        // checked as that side is split; Use One Window is checked while the document is in the combined window.
        NSMenuItem *splitItem = [[NSMenuItem alloc] initWithTitle:@"Split Window" action:@selector(splitWindow:) keyEquivalent:@"2"];
        splitItem.identifier = @"TSShortcut.splitWindow:.0";
        NSMenuItem *vertical = [[NSMenuItem alloc] initWithTitle:@"Split Window Vertically" action:@selector(splitWindow:) keyEquivalent:@"2"];
        vertical.identifier = @"TSShortcut.splitWindow:.vertical";
        [w makeFirstResponder:text];
        d.sourceSplit = YES;
        check([w validateMenuItem:splitItem] && splitItem.state == NSControlStateValueOn, @"Split Window is checked while the source with the keyboard is split");
        d.sourceSplit = NO;
        check([w validateMenuItem:splitItem] && splitItem.state == NSControlStateValueOff, @"and not checked once it is not");
        check([text tryToPerform:@selector(splitWindow:) with:splitItem], @"Split Window reaches the window from the source");
        check(sourceSplits == 1 && previewSplits == 0 && lastSplitSender == splitItem && d.sourceSplit, @"it splits the source with the keyboard in the source");
        check([w validateMenuItem:splitItem] && splitItem.state == NSControlStateValueOn, @"and is then checked");
        [w makeFirstResponder:upper];
        check([w validateMenuItem:splitItem] && splitItem.state == NSControlStateValueOff, @"with the keyboard in the unsplit Preview, it is not checked although the source is split");
        check([upper tryToPerform:@selector(splitWindow:) with:vertical], @"Split Window Vertically reaches the window from the Preview");
        check(previewSplits == 1 && sourceSplits == 1 && lastSplitSender == vertical && d.pdfKitWindow.windowIsSplit, @"it splits the Preview, with the item that says the orientation");
        check([w validateMenuItem:vertical] && vertical.state == NSControlStateValueOn, @"and is checked while the Preview is split");
        [w makeFirstResponder:previewField];
        [w.firstResponder tryToPerform:@selector(splitWindow:) with:splitItem];
        check(previewSplits == 2 && ! d.pdfKitWindow.windowIsSplit && d.sourceSplit, @"from a field on the side of the Preview it unsplits the Preview");
        [w makeFirstResponder:text];
        check([w validateMenuItem:splitItem] && splitItem.state == NSControlStateValueOn, @"back in the source it is checked as the source is split");
        [text tryToPerform:@selector(splitWindow:) with:splitItem];
        check(sourceSplits == 2 && ! d.sourceSplit && previewSplits == 2, @"and unsplits the source");

        // Separate windows: the keyboard is never on the side of the Preview of the combined window.
        d->useFullSplitWindow = NO;
        [w makeFirstResponder:upper];
        check(! [d fullSplitFocusIsInPreview], @"separate windows have no side of the Preview");
        d->useFullSplitWindow = YES;

        NSMenuItem *one = [[NSMenuItem alloc] initWithTitle:@"Use One Window" action:@selector(doMove:) keyEquivalent:@""];
        d.oneWindow = YES;
        check([w validateMenuItem:one] && one.state == NSControlStateValueOn, @"Use One Window is checked in the combined window");
        printf("%d checks\n", checks);
    }
    return 0;
}
'''
counted = switch_action.replace('{\n', '{\n    forwards++; lastSender = sender;\n', 1)
texts = {'combined': forward + '\n' + split + '\n' + validate, 'preview': switch_views, 'focus': focus}
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert texts[which].count(old) == 1, args.mutation
    texts[which] = texts[which].replace(old, new)
program = (program.replace('FORWARD\nSPLIT\nVALIDATE', texts['combined']).replace('FOCUS', texts['focus'])
           .replace('SWITCH_VIEWS', texts['preview']).replace('SWITCH_ACTION_COUNTED', counted))
if not args.mutation:
    # The Preview window's action gets a counter; its body is otherwise the production one.
    verify_embedded(program, fragments[:5])
    assert switch_action.replace('{\n', '{\n    forwards++; lastSender = sender;\n', 1) in program
with tempfile.TemporaryDirectory(prefix='texshop-one-window-switch-') as directory:
    source = Path(directory) / 'test.m'
    source.write_text(program)
    binary = Path(directory) / 'test'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-w', *include_args(root), '-I' + str(root / 'Tests'),
                    '-framework', 'Cocoa', str(source), '-o', str(binary)], check=True)
    home = Path(directory) / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(binary)], timeout=60, env={**os.environ, 'CFFIXED_USER_HOME': str(home)})
    if result.returncode:
        sys.exit(1)
print('PASS run-one-window-switch-views')
