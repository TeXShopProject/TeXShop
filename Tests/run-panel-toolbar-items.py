#!/usr/bin/env python3
"""The source window and the single window offer LaTeX Panel and Matrix Panel toolbar items.

- Both windows list the two items among the items the user can add (with and without the
  Sharing item), the single window keeps them on the source's side, and no default set has them.
- The items send toggleLatexPanel: / toggleMatrixPanel: along the responder chain (no target),
  with the symbols square.grid.3x3 / rectangle.split.3x3.
- The tool tip of each item is its name, not a key of the strings table.
- Like the source window, the single window shows the panels again when it becomes key, so a panel
  hidden for a separate Preview window comes back there too.
- Every translation names them like the Window menu does ("LaTeX Panel..." without the dots).
- The production toggle methods of TSAppDelegate.m run unchanged in an off-screen harness: they
  send the Window menu's own item to displayLatexPanel: / displayMatrixPanel:, so the menu item's
  title and tag follow the panel. No window or panel is shown; the harness has its own HOME and
  TMPDIR and touches no defaults.

--mutation NAME breaks a production line, and the checks must fail.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import source_file

MUTATIONS = {
    # The item is sent to nothing: the toolbar button does nothing.
    'wrong-action': ('TSSendWindowMenuItem(@selector(displayMatrixPanel:));', 'TSSendWindowMenuItem(@selector(displayLatexPanel:));'),
    # The toolbar sends its own item: the Window menu keeps its old title.
    'toolbar-sender': ('[NSApp sendAction:action to:[NSApp delegate] from:item];', '[NSApp sendAction:action to:[NSApp delegate] from:nil];'),
    # The single window loses the item.
    'single-window-missing': ('                skMacrosTID,\n                kLaTeXPanelTID,\n                kMatrixPanelTID,\n', '                skMacrosTID,\n'),
    # The item is in the default set of the source window.
    # The tool tip is the missing key tiToolTipLaTeXPanel.
    'tooltip-key': ('		[toolbarItem setToolTip: [toolbarItem label]];\n', ''),
    # The single window does not bring back a panel hidden for a separate Preview window.
    'single-window-no-reshow': ('	[[TSLaTeXPanelController sharedInstance] observeSourceWindow:fullSplitWindow];\n', ''),
    'in-default-set': ('					kMacrosTID,\n					kLaTeXPanelTID,', '					kMacrosTID,'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
toolbar = source_file(root, 'TSToolbarController.m').read_text()
delegate = source_file(root, 'TSAppDelegate.m').read_text()
document = source_file(root, 'TSDocument.m').read_text(encoding='latin1')

if args.mutation:
    old, new = MUTATIONS[args.mutation]
    if args.mutation == 'in-default-set':
        # Put the items into the first default list of the source window instead.
        start = toolbar.index('- (NSArray *) toolbarDefaultItemIdentifiers:')
        i = toolbar.index('kMacrosTID,', start)
        toolbar = toolbar[:i] + 'kMacrosTID, kLaTeXPanelTID,' + toolbar[i + len('kMacrosTID,'):]
    elif args.mutation == 'tooltip-key':
        if toolbar.count(old) != 2:
            sys.exit('mutation does not apply: ' + args.mutation)
        toolbar = toolbar.replace(old, new, 1)
    elif old in document:
        document = document.replace(old, new, 1)
    elif old in toolbar:
        toolbar = toolbar.replace(old, new, 1)
    elif old in delegate:
        delegate = delegate.replace(old, new, 1)
    else:
        sys.exit('mutation does not apply: ' + args.mutation)

failures = []
def fail(message):
    failures.append(message)

def body(signature):
    return production_method(toolbar, signature)

# 1. Allowed, on the source's side, not in a default set.
allowed = body('- (NSArray *) toolbarAllowedItemIdentifiers: (NSToolbar *) toolbar')
for name, start, end in [('source window', 'if ([toolbarID isEqual:kSourceToolbarIdentifier])', 'if ([toolbarID isEqual:kPDFToolbarIdentifier])'),
                         ('single window', 'if ([toolbarID isEqual:kFullWindowToolbarIdentifier])', None)]:
    i = allowed.index(start)
    part = allowed[i:allowed.index(end, i)] if end else allowed[i:]
    offered = part.split('nil]')[0]
    for item in ('kLaTeXPanelTID', 'kMatrixPanelTID'):
        if item not in offered:
            fail(f'the {name} offers {item}')
side = re.search(r'TSFullSplitSourceItems\(void\)\s*\{(.*?)\}', toolbar, re.S).group(1)
if 'kLaTeXPanelTID' not in side or 'kMatrixPanelTID' not in side:
    fail('the single window keeps the panel items on the source\'s side')
for signature in ('- (NSArray *) toolbarDefaultItemIdentifiers: (NSToolbar *) toolbar', '- (NSArray *) defaultItemIdentifiersOfToolbar: (NSToolbar *) toolbar'):
    text = body(signature)
    if 'kLaTeXPanelTID' in text or 'kMatrixPanelTID' in text:
        fail('no default set has the panel items')

# 2. The items.
for ident, symbol, action in [('kLaTeXPanelTID', 'square.grid.3x3', 'toggleLatexPanel:'), ('kMatrixPanelTID', 'rectangle.split.3x3', 'toggleMatrixPanel:')]:
    m = re.search(r'if \(\[itemIdent isEqual: ' + ident + r'\]\) \{\s*toolbarItem = \[self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"([^"]+)".*?target: (\w+) action: @selector\(([^)]+)\)\];(.*?)return toolbarItem;', toolbar, re.S)
    if not m or '[toolbarItem setToolTip: [toolbarItem label]];' not in m.group(4):
        fail(f'the tool tip of {ident} is its name')
    if not m or m.group(1) != symbol or m.group(2) != 'nil' or m.group(3) != action:
        fail(f'{ident} is a {symbol} button that sends {action} along the responder chain')

# 2b. Both panels come back with the single window as with the source window.
# The Matrix panel is registered by the document; the LaTeX panel registers itself for the windows the document gives it.
latex_panel = (root / 'Sources/Panels/TSLaTeXPanelController.m').read_text(encoding='utf-8')
if '[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:window];' not in latex_panel:
    fail('TSLaTeXPanelController observes the windows it is given becoming key')
for window in ('textWindow', 'fullSplitWindow'):
    line = f'addObserver:[TSMatrixPanelController sharedInstance] selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:{window}];'
    if document.count(line) != 1:
        fail(f'TSMatrixPanelController shows its panel again when the {window} becomes key')
    if document.count(f'[[TSLaTeXPanelController sharedInstance] observeSourceWindow:{window}];') != 1:
        fail(f'TSLaTeXPanelController shows its panel again when the {window} becomes key')
    if f'addObserver:[TSLaTeXPanelController sharedInstance] selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:{window}];' in document:
        fail(f'TSLaTeXPanelController is registered for the {window} once, by itself')

# 3. The names.
interfaces = root / 'Resources' / 'Interfaces'
tables = sorted(interfaces.glob('*.lproj/ToolbarItems.strings'))
if len(tables) != 12:
    fail('twelve ToolbarItems tables')
for table in tables:
    lang = table.parent
    strings = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(table)], capture_output=True, text=True)
    local = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(lang / 'Localizable.strings')], capture_output=True, text=True)
    import json
    s, l = json.loads(strings.stdout), json.loads(local.stdout)
    for key, menu in (('LaTeXPanel', 'LaTeX Panel...'), ('MatrixPanel', 'Matrix Panel...')):
        want = l[menu].rstrip('.…').rstrip()
        for prefix in ('tiLabel', 'tiPaletteLabel'):
            if s.get(prefix + key) != want:
                fail(f'{lang.name}: {prefix}{key} is “{want}”, the name of the Window menu item (it is {s.get(prefix + key)!r})')

# 4. The toggles, run.
toggles = delegate[delegate.index('static void TSSendWindowMenuItem(SEL action)'):delegate.index('- (IBAction)displayLatexPanel:(id)sender\n')]
fragments = [('statements:toggles', delegate, toggles)] if not args.mutation else []
program = r'''
#import <Cocoa/Cocoa.h>
@interface TSAppDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSMutableArray *log;
@end
@implementation TSAppDelegate
- (IBAction)displayLatexPanel:(id)sender { [self.log addObject:@[@"latex", sender ?: [NSNull null]]]; }
- (IBAction)displayMatrixPanel:(id)sender { [self.log addObject:@[@"matrix", sender ?: [NSNull null]]]; }
''' + toggles + r'''
@end
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        TSAppDelegate *d = [TSAppDelegate new]; d.log = [NSMutableArray array];
        NSApp.delegate = d;
        NSMenu *windows = [[NSMenu alloc] initWithTitle:@"Window"];
        NSMenuItem *latex = [windows addItemWithTitle:@"LaTeX Panel..." action:@selector(displayLatexPanel:) keyEquivalent:@""];
        NSMenuItem *matrix = [windows addItemWithTitle:@"Matrix Panel..." action:@selector(displayMatrixPanel:) keyEquivalent:@""];
        NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
        [[main addItemWithTitle:@"Window" action:nil keyEquivalent:@""] setSubmenu:windows];
        NSApp.mainMenu = main; NSApp.windowsMenu = windows;
        NSToolbarItem *button = [[NSToolbarItem alloc] initWithItemIdentifier:@"x"];
        [d toggleLatexPanel:button];
        [d toggleMatrixPanel:button];
        BOOL ok = d.log.count == 2 && [d.log[0][0] isEqual:@"latex"] && d.log[0][1] == latex
               && [d.log[1][0] isEqual:@"matrix"] && d.log[1][1] == matrix;
        printf(ok ? "toggles ok\n" : "toggles wrong\n");
        return ok ? 0 : 1;
    }
}
'''
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory() as tmp:
    src, exe = Path(tmp, 'h.m'), Path(tmp, 'h')
    src.write_text(program)
    env = dict(os.environ, HOME=tmp, TMPDIR=tmp + '/')
    build = subprocess.run(['clang', '-fobjc-arc', '-framework', 'Cocoa', str(src), '-o', str(exe)], capture_output=True, text=True)
    if build.returncode:
        fail('harness does not build:\n' + build.stderr[-2000:])
    else:
        run = subprocess.run([str(exe)], capture_output=True, text=True, env=env, timeout=60)
        if run.returncode:
            fail('the toolbar items send the Window menu\'s own items to the panels\' commands: ' + run.stdout + run.stderr)

if failures:
    for f in failures:
        print('FAIL:', f, file=sys.stderr)
    sys.exit(1)
print('PASS: LaTeX Panel and Matrix Panel toolbar items' + (f' (mutation {args.mutation} survived!)' if args.mutation else ''))
if args.mutation:
    sys.exit(2)
