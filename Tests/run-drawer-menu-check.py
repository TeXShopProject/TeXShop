#!/usr/bin/env python3
"""Check that Preview › Drawer is checked while the drawer is shown, and only then (#102).

TSDrawerSide.m (TSCheckDrawerItem) and the Experiment panel's source responder (ScrapTextView.m) run unchanged in an
isolated harness, without launching TeXShop or showing a window; the drawer is one whose state the harness sets. The
item is checked while the drawer is open or opening, and not while it is closed or closing, or without a drawer. One
and the same menu item, checked for a document, is then validated by each other place the command can go: the
Experiment panel's source and output, and the application when no Preview takes it. Each leaves it unchecked and off.
The source is also checked: the Preview view, the single window, the Experiment output and the application validate
the item with TSCheckDrawerItem and the drawer they open and close (or none).
--mutation no-opening leaves a drawer that is opening unchecked, closing checks a drawer that is closing, no-view
drops the check from the Preview view, no-window from the single window, no-experiment from the Experiment source,
no-app from the application. The test must then fail.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from pathlib import Path
from production_fragments import closing_brace, objc_class, verify_embedded
from source_tree import include_args, source_file

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['no-opening', 'closing', 'no-view', 'no-window', 'no-experiment', 'no-app'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

side = source_file(root, 'TSDrawerSide.m').read_text(encoding='utf-8')
view = source_file(root, 'MyPDFKitView.m').read_text(encoding='utf-8')
window = source_file(root, 'TSFullSplitWindow.m').read_text(encoding='utf-8')
scrap_text = source_file(root, 'ScrapTextView.m').read_text(encoding='utf-8')
scrap_pdf = source_file(root, 'ScrapPDFKitView.m').read_text(encoding='utf-8')
app = source_file(root, 'TSAppDelegate.m').read_text(encoding='utf-8')


def method(source, signature):
    assert source.count(signature) == 1, f'{signature!r} is not in the file once'
    begin = source.index(signature)
    return source[begin:closing_brace(source, source.index('{', begin))]


marker = 'void TSCheckDrawerItem(NSMenuItem *item, NSDrawer *_Nullable drawer)\n'
function = method(side, marker)
source_responder = objc_class(scrap_text, 'TSExperimentSourceResponder')
experiment_check = '    if (item.action == @selector(toggleDrawer:))\n        TSCheckDrawerItem(item, nil);\n'
app_check = '    if ([anItem action] == @selector(toggleDrawer:)) {\n        TSCheckDrawerItem(anItem, nil);\n        return NO;\n    }\n'
fragments = [('function: TSCheckDrawerItem', side, function),
             ('class: TSExperimentSourceResponder', scrap_text, source_responder),
             ('statements: application validation of Drawer', app, app_check)]

view_check = '    if (anItem.action == @selector(toggleDrawer:))\n        TSCheckDrawerItem(anItem, _drawer);\n'
window_check = '    if (item.action == @selector(toggleDrawer:))\n        TSCheckDrawerItem(item, [self myDocument].myPDFKitView.drawer);\n'
if args.mutation == 'no-view':
    view = replace_counted(view, view_check, '', args.mutation)
if args.mutation == 'no-window':
    window = replace_counted(window, window_check, '', args.mutation)

failures = []
if view_check not in method(view, '- (BOOL) validateMenuItem:(NSMenuItem *)anItem\n'):
    failures.append('the Preview view does not check Drawer with the drawer it opens and closes')
if window_check not in method(window, '- (BOOL)validateMenuItem:(NSMenuItem *)item\n'):
    failures.append('the single window does not check Drawer with the drawer of the document\'s Preview')
output_responder = objc_class(scrap_pdf, 'TSExperimentOutputResponder')
if experiment_check not in method(output_responder, '- (BOOL)validateMenuItem:(NSMenuItem *)item\n'):
    failures.append('the Experiment output leaves a check of Drawer')
# Both toggle the drawer they check; the application takes the command and does nothing.
assert 'TSDrawerToggle(_drawer, self);' in view, 'toggleDrawer: of the Preview view does not toggle _drawer'
assert '[[self myDocument].myPDFKitView toggleDrawer:sender];' in window, 'the single window does not pass toggleDrawer: to the Preview'
assert '- (IBAction)toggleDrawer:(id)sender\n{\n}\n' in app, 'the application does not take Drawer when no Preview does'
assert app_check in method(app, '- (BOOL)validateMenuItem:(NSMenuItem *)anItem\n'), 'the application does not validate Drawer'
if failures:
    for failure in failures:
        print(f'FAIL: {failure}')
    if args.mutation:
        print(f'PASS: detected mutation {args.mutation}: FAIL: {failures[0]}')
        sys.exit(0)
    sys.exit(1)
if args.mutation in ('no-view', 'no-window'):
    sys.exit(f'FAIL: mutation {args.mutation} was not detected')
print('PASS: the Preview view, the single window and the Experiment output check Drawer with the drawer they open and close')

if args.mutation == 'no-opening':
    function = replace_counted(function, ' || state == NSDrawerOpeningState', '', args.mutation)
if args.mutation == 'closing':
    function = replace_counted(function, ' || state == NSDrawerOpeningState', ' || state == NSDrawerOpeningState || state == NSDrawerClosingState', args.mutation)
if args.mutation == 'no-experiment':
    source_responder = replace_counted(source_responder, experiment_check, '', args.mutation)
if args.mutation == 'no-app':
    app_check = replace_counted(app_check, '        TSCheckDrawerItem(anItem, nil);\n', '', args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TSExperimentPanelResponder.h"
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

FUNCTION

SOURCE_RESPONDER

// A drawer whose state the harness sets; it is never shown.
@interface FakeDrawer : NSDrawer
@property NSInteger fakeState;
@end
@implementation FakeDrawer
- (NSInteger)state { return self.fakeState; }
@end

// A Preview: it checks Drawer with its drawer, as MyPDFKitView does.
@interface FakePreview : NSResponder <NSMenuItemValidation>
@property NSDrawer *drawer;
@end
@implementation FakePreview
- (void)toggleDrawer:(id)sender {}
- (BOOL)validateMenuItem:(NSMenuItem *)anItem
{
    if (anItem.action == @selector(toggleDrawer:))
        TSCheckDrawerItem(anItem, self.drawer);
    return YES;
}
@end

// The application, when no Preview takes Drawer.
@interface FakeApplication : NSObject <NSMenuItemValidation>
@end
@implementation FakeApplication
- (void)toggleDrawer:(id)sender {}
- (BOOL)validateMenuItem:(NSMenuItem *)anItem
{
APP_CHECK
    return YES;
}
@end

static void Check(BOOL ok, const char *what) { if (!ok) { printf("FAIL: %s\n", what); fflush(stdout); exit(1); } }

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Drawer" action:@selector(toggleDrawer:) keyEquivalent:@""];
    FakeDrawer *drawer = [[FakeDrawer alloc] initWithContentSize:NSMakeSize(200, 400) preferredEdge:NSMinXEdge];
    Check(drawer.state == NSDrawerClosedState, "the fake drawer starts closed");

    TSCheckDrawerItem(item, drawer);
    Check(item.state == NSControlStateValueOff, "a closed drawer leaves Drawer unchecked");
    drawer.fakeState = NSDrawerOpeningState;
    TSCheckDrawerItem(item, drawer);
    Check(item.state == NSControlStateValueOn, "a drawer that is opening checks Drawer");
    drawer.fakeState = NSDrawerOpenState;
    TSCheckDrawerItem(item, drawer);
    Check(item.state == NSControlStateValueOn, "an open drawer checks Drawer");
    drawer.fakeState = NSDrawerClosingState;
    TSCheckDrawerItem(item, drawer);
    Check(item.state == NSControlStateValueOff, "a drawer that is closing clears the check");
    item.state = NSControlStateValueOn;
    TSCheckDrawerItem(item, nil);
    Check(item.state == NSControlStateValueOff, "no drawer leaves Drawer unchecked");

    // One item in the Preview menu, as in the menu bar: checked for a document with its drawer open, then
    // validated by the other places the command can go.
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Preview"];
    [menu addItem:item];
    FakePreview *preview = [FakePreview new];
    preview.drawer = drawer;
    drawer.fakeState = NSDrawerOpenState;
    item.target = preview;
    [menu update];
    Check(item.enabled && item.state == NSControlStateValueOn, "the document checks Drawer while its drawer is open");
    // The target of an item is weak: the harness keeps each one.
    TSExperimentSourceResponder *experiment = [TSExperimentSourceResponder new];
    FakeApplication *application = [FakeApplication new];
    item.target = experiment;
    [menu update];
    Check(!item.enabled && item.state == NSControlStateValueOff, "the Experiment source leaves Drawer off and unchecked");
    item.target = preview;
    [menu update];
    Check(item.state == NSControlStateValueOn, "the document checks Drawer again");
    item.target = application;
    [menu update];
    Check(!item.enabled && item.state == NSControlStateValueOff, "with no Preview Drawer is off and unchecked");
    puts("PASS: Drawer is checked while the drawer is open or opening, and nowhere else");
} return 0; }
'''
program = program.replace('FUNCTION', function).replace('SOURCE_RESPONDER', source_responder).replace('APP_CHECK', app_check)
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='texshop-drawer-menu-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text('#import "TSDrawerSide.h"\n#import "TSDrawerPlace.h"\n' + program, encoding='utf-8')
    built = subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-w', '-fobjc-arc', '-framework', 'Cocoa',
                            *include_args(root), str(temp / 'test.m'), '-o', str(temp / 'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(temp / 'test')], timeout=120, env=environment, capture_output=True, text=True)
    print(result.stdout, end='')
    print(result.stderr, end='', file=sys.stderr)
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit(1)
