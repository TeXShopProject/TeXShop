#!/usr/bin/env python3
"""Window > Next Source Window and Previous Source Window go through the source windows in the order of the Window menu
and go on at the other end of the list; from a Preview they begin at its place in the list, and from a panel at the
place of the main window. Minimized windows are passed over (#126). A file that opens its root file comes back to the
front whatever that order is. The production code runs unchanged with stand-ins for the windows; no window is shown.

--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
from production_fragments import method as fragment
from mutation_outcome import replace_counted
import subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
delegate = (root / 'Sources/App/TSAppDelegate.m').read_text(encoding='utf-8')
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin-1')
functions = '\n'.join(fragment(delegate, s) for s in ('static BOOL TSIsOpenSourceWindow(', 'static NSWindow * _Nullable TSSourceWindowListedNextTo('))
methods = '\n'.join(fragment(delegate, s) for s in ('- (void)bringSourceWindowForwardByStep:', '- (IBAction)nextTeXWindow:', '- (IBAction)previousTeXWindow:'))
front = fragment(rootfile, '- (void)bringSourceWindowFront')
opening = rootfile[rootfile.rindex('} else if (task == RootForOpening) {'):]
opening = opening[opening.index('{') + 1:opening.index('} else if (task == RootForSwitchWindow)')]

MUTATIONS = {
    'no-wrap': ('distance <= count; distance++) {', 'distance <= count && start + step * distance >= 0 && start + step * distance < count; distance++) {'),
    'reversed': ('[self bringSourceWindowForwardByStep:1]', '[self bringSourceWindowForwardByStep:-1]'),
    'previous-forward': ('[self bringSourceWindowForwardByStep:-1]', '[self bringSourceWindowForwardByStep:1]'),
    'closed-source': ('! sourceWindow.wasClosed && ', ''),
    'closed-combined': ('! combinedWindow.wasClosed && ', ''),
    'hidden-source': (' && ! [sourceWindow.myDocument useFullSplitWindow]', ''),
    'minimized': ('! window.isMiniaturized && ', ''),
    'minimized-place': ('(target == current || TSIsOpenSourceWindow(target))', '(target == current || TSIsOpenSourceWindow(target)) && ! [target isMiniaturized]'),
    'visible-only': ('! window.isMiniaturized && ', '! window.isMiniaturized && window.isVisible && '),
    'preview-place': ('(target == current || TSIsOpenSourceWindow(target))', 'TSIsOpenSourceWindow(target)'),
    'panel-place': ('[NSApp mainWindow] : key', 'key : key'),
    'chapter-combined': ('useFullSplitWindow ? fullSplitWindow : textWindow', 'textWindow'),
    'chapter-hidden': ('if (window.isVisible)', 'if (YES)'),
    'root-setting-reversed': ('if([SUD boolForKey:MiniaturizeRootFileKey])', 'if(![SUD boolForKey:MiniaturizeRootFileKey])'),
    'chapter-stays-behind': ('[self performSelector:@selector(bringSourceWindowFront) withObject:nil afterDelay:0];', ';'),
}
mutation = sys.argv[1].replace('--mutation=', '') if len(sys.argv) > 1 else ''
production = functions + '\n//SPLIT\n' + methods + '\n//SPLIT\n' + front + '\n//SPLIT\n' + opening
if mutation:
    if mutation not in MUTATIONS:
        raise SystemExit('unknown mutation ' + mutation)
    production = replace_counted(production, *MUTATIONS[mutation], mutation)
production = production.replace('[NSApp keyWindow]', 'gKey').replace('[NSApp mainWindow]', 'gMain').replace('[NSApp windowsMenu]', 'gMenu')
functions, methods, front, opening = production.split('\n//SPLIT\n')

program = r'''
#import <Cocoa/Cocoa.h>
static NSWindow *gKey, *gMain; static NSMenu *gMenu;
@interface TSDocument : NSObject { @public NSWindow *textWindow, *fullSplitWindow; }
@property BOOL useFullSplitWindow; - (void)bringSourceWindowFront; - (void)openedRoot:(TSDocument *)obj; - (NSWindow *)textWindow; @end
@interface Settings : NSObject @property BOOL minimizes; @end
@implementation Settings - (BOOL)boolForKey:(NSString *)key { return [key isEqual:@"MiniaturizeRootFile"] && self.minimizes; } @end
static Settings *SUD; static NSString *const MiniaturizeRootFileKey = @"MiniaturizeRootFile";
@interface Window : NSWindow @property BOOL shown, inDock; @property int minimized; @end
@implementation Window
- (void)makeKeyAndOrderFront:(id)sender { gKey = gMain = self; }
- (BOOL)isVisible { return self.shown; }
- (BOOL)isMiniaturized { return self.inDock; }
- (void)miniaturize:(id)sender { self.minimized++; }
@end
@interface TSTextEditorWindow : Window @property BOOL wasClosed; @property (strong) TSDocument *myDocument; @end
@implementation TSTextEditorWindow @end
@interface TSFullSplitWindow : Window @property BOOL wasClosed; @property (strong) TSDocument *myDocument; @end
@implementation TSFullSplitWindow @end
@implementation TSDocument
@synthesize useFullSplitWindow;
- (NSWindow *)textWindow { return textWindow; }
- (void)openedRoot:(TSDocument *)obj {
OPENING
}
FRONT
@end
FUNCTIONS
@interface Delegate : NSObject @end
@implementation Delegate
METHODS
@end
static int failures;
static void check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static id make(Class kind, NSString *title) {
    Window *w = [[kind alloc] initWithContentRect:NSMakeRect(0, 0, 50, 50) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO; w.title = title; w.shown = YES;
    if (kind != Window.class) { TSDocument *d = [TSDocument new]; [(TSTextEditorWindow *)w setMyDocument:d]; d.useFullSplitWindow = kind == TSFullSplitWindow.class; }
    return w; }
static void list(NSArray *windows) {
    gMenu = [NSMenu new]; [gMenu addItemWithTitle:@"Next Source Window" action:@selector(nextTeXWindow:) keyEquivalent:@""]; [gMenu addItem:NSMenuItem.separatorItem];
    for (NSWindow *w in windows) [gMenu addItemWithTitle:w.title action:@selector(makeKeyAndOrderFront:) keyEquivalent:@""].target = w; }
static NSString *walk(NSWindow *from, BOOL forward, int steps) {
    Delegate *d = [Delegate new]; NSMutableArray *names = [NSMutableArray array]; gKey = gMain = from;
    while (steps--) { forward ? [d nextTeXWindow:nil] : [d previousTeXWindow:nil]; [names addObject:gKey.title ?: @"-"]; }
    return [names componentsJoinedByString:@" "]; }
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    // Made in another order than they are listed.
    TSTextEditorWindow *c = make(TSTextEditorWindow.class, @"c"), *a = make(TSTextEditorWindow.class, @"a"); TSFullSplitWindow *b = make(TSFullSplitWindow.class, @"b");
    Window *preview = make(Window.class, @"b.pdf"), *console = make(Window.class, @"0");
    list(@[console, a, b, preview, c]);
    check([walk(a, YES, 4) isEqual:@"b c a b"], @"Next goes down the list and on at its top");
    check([walk(a, NO, 4) isEqual:@"c b a c"], @"Previous goes up the list and on at its end");
    check([walk(preview, YES, 1) isEqual:@"c"] && [walk(preview, NO, 1) isEqual:@"b"], @"from a Preview, the source next to it");
    check([walk(console, NO, 1) isEqual:@"c"] && [walk(console, YES, 1) isEqual:@"a"], @"from the top of the list");
    Window *panel = make(Window.class, @"panel"); Delegate *d = [Delegate new];
    gKey = panel; gMain = b; [d nextTeXWindow:nil]; check(gKey == c, @"from a panel, next to the main window");
    gKey = gMain = nil; [d nextTeXWindow:nil]; check(gKey == a, @"with no window in front, the first");
    gKey = gMain = nil; [d previousTeXWindow:nil]; check(gKey == c, @"with no window in front, the last");
    // Closed windows, and the source window of a document that uses one window.
    TSTextEditorWindow *closed = make(TSTextEditorWindow.class, @"closed"), *hidden = make(TSTextEditorWindow.class, @"hidden"); closed.wasClosed = YES; hidden.myDocument.useFullSplitWindow = YES;
    TSFullSplitWindow *shut = make(TSFullSplitWindow.class, @"shut"); shut.wasClosed = YES;
    list(@[a, closed, hidden, shut, c]); check([walk(a, YES, 2) isEqual:@"c a"], @"windows that are not open are passed over");
    list(@[preview, a]); check([walk(a, YES, 2) isEqual:@"a a"] && [walk(a, NO, 1) isEqual:@"a"], @"the only source stays in front");
    list(@[preview]); gKey = preview; [d nextTeXWindow:nil]; check(gKey == preview, @"nothing happens without a source");
    // Minimized windows stay in the Dock.
    list(@[a, b, preview, c]); b.inDock = YES; check([walk(a, YES, 2) isEqual:@"c a"] && [walk(a, NO, 2) isEqual:@"c a"], @"a minimized source is passed over");
    check([walk(preview, NO, 1) isEqual:@"a"], @"from a Preview, past its minimized source");
    check([walk(b, YES, 1) isEqual:@"c"] && [walk(b, NO, 1) isEqual:@"a"], @"from a minimized source, next to its place");
    a.shown = c.shown = NO; check([walk(a, YES, 1) isEqual:@"c"] && [walk(a, NO, 1) isEqual:@"c"], @"a source not visible and not minimized is brought up"); a.shown = c.shown = YES;
    c.inDock = YES; check([walk(a, YES, 1) isEqual:@"a"] && [walk(a, NO, 1) isEqual:@"a"], @"the only source not minimized stays in front");
    a.inDock = YES; gKey = gMain = nil; [d nextTeXWindow:nil]; check(gKey == nil, @"nothing happens with every source minimized");
    gKey = preview; [d previousTeXWindow:nil]; check(gKey == preview, @"a Preview stays in front with every source minimized"); a.inDock = b.inDock = c.inDock = NO;
    // The source window a PDF opened by itself has without showing it is not in the menu: with it in [NSApp windows] the commands stopped at either end.
    TSTextEditorWindow *pdfSource = make(TSTextEditorWindow.class, @"b.pdf"); pdfSource.shown = NO; list(@[a, preview, c]);
    check([walk(a, YES, 3) isEqual:@"c a c"] && [walk(a, NO, 3) isEqual:@"c a c"], @"a PDF opened by itself does not stop the commands");
    // The file that opens its root.
    TSDocument *chapter = [TSDocument new]; chapter->textWindow = a; chapter->fullSplitWindow = b;
    gKey = c; [chapter bringSourceWindowFront]; check(gKey == a, @"the chapter comes back");
    chapter.useFullSplitWindow = YES; gKey = c; [chapter bringSourceWindowFront]; check(gKey == b, @"the chapter in one window comes back");
    b.shown = NO; gKey = c; [chapter bringSourceWindowFront]; check(gKey == c, @"a window not shown is not brought up");
    // What follows once the root has opened: it is minimized, or the chapter comes back, by the setting.
    for (NSNumber *minimizes in @[@NO, @YES]) {
        TSTextEditorWindow *rootWindow = make(TSTextEditorWindow.class, @"root"); TSDocument *book = rootWindow.myDocument; book->textWindow = rootWindow;
        SUD = [Settings new]; SUD.minimizes = minimizes.boolValue; chapter.useFullSplitWindow = NO; gKey = rootWindow;
        [chapter openedRoot:book]; check(gKey == rootWindow && !rootWindow.minimized, @"nothing happens before the root has come up");
        // As long as it takes on a busy Mac.
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:5];
        while (gKey == rootWindow && !rootWindow.minimized && limit.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        check(rootWindow.minimized == minimizes.intValue && gKey == (minimizes.boolValue ? rootWindow : a), [NSString stringWithFormat:@"after the root has opened, with Miniaturize Root File %@", minimizes.boolValue ? @"on" : @"off"]);
    }
    if (!failures) puts("PASS"); return failures != 0;
} }
'''.replace('OPENING', opening).replace('FRONT', front).replace('FUNCTIONS', functions).replace('METHODS', methods)
with tempfile.TemporaryDirectory() as folder:
    source = Path(folder) / 'probe.m'
    source.write_text(program)
    subprocess.run(['clang', '-fobjc-arc', '-Wall', '-Werror', '-Wno-objc-method-access', '-framework', 'Cocoa', source, '-o', Path(folder) / 'probe'], check=True)
    raise SystemExit(subprocess.run([Path(folder) / 'probe'], timeout=60).returncode)
