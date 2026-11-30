#!/usr/bin/env python3
"""Preview > Switch Views in the combined window (#83).

In the combined window the menu item was dimmed and its shortcut beeped, since only the Preview window
answered it. The combined window now passes it to the Preview window, which keeps the split of the
preview there as well: the split parts change places, and an unsplit preview changes between its two
views (#25, #60). It works with the keyboard in the preview and in the source. The production methods
run unchanged in an off-screen window with stand-ins for the document and the Preview window; what
switching does to the parts is checked in run-preview-switch-views.py. Nothing is shown on screen and
no user settings are read.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

MUTATIONS = {
    'not-answered': ('combined', '- (void)switchSplitViews: (id)sender\n{\n    [self.myDocument.pdfKitWindow switchSplitViews: sender];\n}',
                     '- (void)notSwitchSplitViews: (id)sender\n{\n    [self.myDocument.pdfKitWindow switchSplitViews: sender];\n}'),
    'not-passed-on': ('combined', '    [self.myDocument.pdfKitWindow switchSplitViews: sender];\n', '    ;\n'),
    'always-parts': ('preview', '    if (self.windowIsSplit)\n', '    if (YES)\n'),
    # Window > Split Window and Use One Window are checked in the combined window as the document says.
    'menu-state-not-asked': ('combined', '    if (item.action == @selector(splitWindow:) || item.action == @selector(doMove:))\n        return [self.myDocument validateMenuItem:item];\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
combined = source_file(root, 'TSFullSplitWindow.m').read_text(encoding='latin1')
preview = source_file(root, 'TSPreviewWindow.m').read_text(encoding='latin1')

def fail(message):
    print('FAIL:', message, file=sys.stderr)
    sys.exit(1)

forward = production_method(combined, '- (void)switchSplitViews: (id)sender')
validate = production_method(combined, '- (BOOL)validateMenuItem:(NSMenuItem *)item')
switch_views = production_method(preview, '- (void)switchViews\n')
switch_action = production_method(preview, '- (void)switchSplitViews: (id)sender')
fragments = [('complete method:switchSplitViews: (combined)', combined, forward),
             ('complete method:validateMenuItem: (combined)', combined, validate),
             ('complete method:switchViews', preview, switch_views),
             ('complete method:switchSplitViews: (preview)', preview, switch_action)]
if '- (void)switchSplitViews: (id)sender;' not in source_file(root, 'TSFullSplitWindow.h').read_text(encoding='latin1'):
    fail('TSFullSplitWindow declares switchSplitViews:')
document = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')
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
for nib in sorted((root / 'Resources/Interfaces').glob('*.lproj/MainMenu.nib/designable.nib')):
    text = nib.read_text(encoding='utf-8')
    if 'doSeparateWindows:' in text or text.count('selector="doMove:"') != 1:
        fail(f'{nib.parent.parent.name}: Window has Use One Window and no Use Separate Windows')
if 'switchSplitViews:' in validate:
    fail('the combined window leaves Switch Views enabled as the Preview window does')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
static int partSwitches, viewSwitches, forwards;
static id lastSender;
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
@end
@implementation TSPreviewWindow
- (void)switchSplitParts { partSwitches++; }
SWITCH_VIEWS
SWITCH_ACTION_COUNTED
@end
@interface TSDocument : NSObject
@property TSPreviewWindow *pdfKitWindow;
@property BOOL sourceSplit, oneWindow;
@end
@implementation TSDocument
// As TSDocument: Split Window is checked while the source is split, Use One Window while it is on.
- (void)splitWindow:(id)sender {}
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
        NSView *sourceSide = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 600)];
        NSTextView *text = [[NSTextView alloc] initWithFrame:sourceSide.bounds];
        [sourceSide addSubview:text];
        NSSplitView *parts = [[NSSplitView alloc] initWithFrame:NSMakeRect(600, 0, 600, 600)];
        MyPDFKitView *upper = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 600, 300)];
        MyPDFKitView *lower = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 300, 600, 300)];
        [parts addSubview:upper]; [parts addSubview:lower];
        [w.contentView addSubview:sourceSide]; [w.contentView addSubview:parts];
        TSDocument *d = [TSDocument new];
        d.pdfKitWindow = [TSPreviewWindow new];
        d.pdfKitWindow.myPDFKitView = upper;
        w.myDocument = d;

        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Switch Views" action:@selector(switchSplitViews:) keyEquivalent:@"2"];
        item.keyEquivalentModifierMask = NSEventModifierFlagOption;
        check([w respondsToSelector:@selector(switchSplitViews:)], @"the combined window answers Switch Views");
        check([w validateMenuItem:item], @"Switch Views is enabled in the combined window");

        // The preview is split: the keyboard in the lower part, then in the source.
        d.pdfKitWindow.windowIsSplit = YES;
        [w makeFirstResponder:lower];
        check([lower tryToPerform:@selector(switchSplitViews:) with:item], @"Switch Views reaches the window from the preview");
        check(forwards == 1 && lastSender == item && partSwitches == 1 && viewSwitches == 0, @"the split parts change places");
        [w makeFirstResponder:text];
        check([text tryToPerform:@selector(switchSplitViews:) with:item], @"Switch Views reaches the window from the source");
        check(forwards == 2 && partSwitches == 2 && viewSwitches == 0, @"the parts change places again, also with the keyboard in the source");

        // The preview is not split: the two views of the one part (#60).
        d.pdfKitWindow.windowIsSplit = NO;
        [lower removeFromSuperview];
        [w makeFirstResponder:upper];
        check([upper tryToPerform:@selector(switchSplitViews:) with:item], @"Switch Views reaches the window from the unsplit preview");
        check(forwards == 3 && partSwitches == 2 && viewSwitches == 1, @"the unsplit preview changes to its other view");
        [w makeFirstResponder:text];
        [text tryToPerform:@selector(switchSplitViews:) with:item];
        check(forwards == 4 && viewSwitches == 2, @"and back, also with the keyboard in the source");

        // Window > Split Window splits the source in the combined window and is checked while it is split,
        // and Window > Use One Window is checked while the document is in the combined window.
        NSMenuItem *split = [[NSMenuItem alloc] initWithTitle:@"Split Window" action:@selector(splitWindow:) keyEquivalent:@""];
        d.sourceSplit = YES;
        check([w validateMenuItem:split] && split.state == NSControlStateValueOn, @"Split Window is checked while the source is split");
        d.sourceSplit = NO;
        check([w validateMenuItem:split] && split.state == NSControlStateValueOff, @"and not checked once it is not");
        NSMenuItem *one = [[NSMenuItem alloc] initWithTitle:@"Use One Window" action:@selector(doMove:) keyEquivalent:@""];
        d.oneWindow = YES;
        check([w validateMenuItem:one] && one.state == NSControlStateValueOn, @"Use One Window is checked in the combined window");
        printf("%d checks\n", checks);
    }
    return 0;
}
'''
counted = switch_action.replace('{\n', '{\n    forwards++; lastSender = sender;\n', 1)
texts = {'combined': forward + '\n' + validate, 'preview': switch_views}
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert texts[which].count(old) == 1, args.mutation
    texts[which] = texts[which].replace(old, new)
program = (program.replace('FORWARD\nVALIDATE', texts['combined'])
           .replace('SWITCH_VIEWS', texts['preview']).replace('SWITCH_ACTION_COUNTED', counted))
if not args.mutation:
    # The Preview window's action gets a counter; its body is otherwise the production one.
    verify_embedded(program, fragments[:3])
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
