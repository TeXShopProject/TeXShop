#!/usr/bin/env python3
"""Check that Preview › Drawer is checked while the drawer is shown (#102).

TSCheckDrawerItem (MyPDFKitView.h) runs unchanged in an isolated harness, without launching TeXShop or showing a
window: a drawer whose state the harness sets stands for the drawer of the Preview window. The item is checked while
the drawer is open or opening, and not while it is closed or closing, or when there is no drawer; an item checked
before is cleared again. The source is also checked: the Preview view validates toggleDrawer: with the drawer it opens
and closes, and the single window with the drawer of the document's Preview.
--mutation no-opening leaves a drawer that is opening unchecked, closing checks a drawer that is closing,
no-view drops the check from the Preview view, no-window drops it from the single window. The test must then fail.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from pathlib import Path
from production_fragments import closing_brace, verify_embedded
from source_tree import include_args, source_file

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['no-opening', 'closing', 'no-view', 'no-window'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

header = source_file(root, 'MyPDFKitView.h').read_text(encoding='utf-8')
marker = 'static inline void TSCheckDrawerItem('
assert header.count(marker) == 1, 'TSCheckDrawerItem is not in MyPDFKitView.h once'
start = header.index(marker)
function = header[start:closing_brace(header, header.index('{', start))]
fragments = [('function: TSCheckDrawerItem', header, function)]

view = source_file(root, 'MyPDFKitView.m').read_text(encoding='utf-8')
window = source_file(root, 'TSFullSplitWindow.m').read_text(encoding='utf-8')
view_check = '    if (anItem.action == @selector(toggleDrawer:))\n        TSCheckDrawerItem(anItem, _drawer);\n'
window_check = '    if (item.action == @selector(toggleDrawer:))\n        TSCheckDrawerItem(item, [self myDocument].myPDFKitView.drawer);\n'
if args.mutation == 'no-view':
    view = replace_counted(view, view_check, '', args.mutation)
if args.mutation == 'no-window':
    window = replace_counted(window, window_check, '', args.mutation)


def validate_method(source, signature):
    """The validateMenuItem: method of a production file."""
    assert source.count(signature) == 1, f'{signature} is not in the file once'
    begin = source.index(signature)
    return source[begin:closing_brace(source, source.index('{', begin))]


failures = []
if view_check not in validate_method(view, '- (BOOL) validateMenuItem:(NSMenuItem *)anItem\n'):
    failures.append('the Preview view does not check Drawer with the drawer it opens and closes')
if window_check not in validate_method(window, '- (BOOL)validateMenuItem:(NSMenuItem *)item\n'):
    failures.append('the single window does not check Drawer with the drawer of the document\'s Preview')
# Both toggle the drawer they check.
assert '[_drawer toggle: self];' in view, 'toggleDrawer: of the Preview view does not toggle _drawer'
assert '[[self myDocument].myPDFKitView toggleDrawer:sender];' in window, 'the single window does not pass toggleDrawer: to the Preview'
if failures:
    for failure in failures:
        print(f'FAIL: {failure}')
    if args.mutation:
        print(f'PASS: detected mutation {args.mutation}: FAIL: {failures[0]}')
        sys.exit(0)
    sys.exit(1)
if args.mutation in ('no-view', 'no-window'):
    sys.exit(f'FAIL: mutation {args.mutation} was not detected')
print('PASS: the Preview view and the single window check Drawer with the drawer they open and close')

if args.mutation == 'no-opening':
    function = replace_counted(function, ' || state == NSDrawerOpeningState', '', args.mutation)
if args.mutation == 'closing':
    function = replace_counted(function, ' || state == NSDrawerOpeningState', ' || state == NSDrawerOpeningState || state == NSDrawerClosingState', args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>

FUNCTION

// A drawer whose state the harness sets; it is never shown.
@interface FakeDrawer : NSDrawer
@property NSInteger fakeState;
@end
@implementation FakeDrawer
- (NSInteger)state { return self.fakeState; }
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
    drawer.fakeState = NSDrawerOpenState;
    TSCheckDrawerItem(item, drawer);
    drawer.fakeState = NSDrawerClosedState;
    TSCheckDrawerItem(item, drawer);
    Check(item.state == NSControlStateValueOff, "a drawer closed again clears the check");
    item.state = NSControlStateValueOn;
    TSCheckDrawerItem(item, nil);
    Check(item.state == NSControlStateValueOff, "no drawer leaves Drawer unchecked");
    puts("PASS: Drawer is checked while the drawer is open or opening, and not while it is closed or closing");
} return 0; }
'''
program = program.replace('FUNCTION', function)
verify_embedded(program, fragments if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-drawer-menu-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text(program)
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
