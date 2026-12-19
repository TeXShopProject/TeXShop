#!/usr/bin/env python3
"""The magnification field of the Preview and image window toolbars applies a magnification typed
in it also when the field is left with Tab or a click elsewhere, as Return does
(TSApplyMagnificationFieldWhenLeft, Sources/Preview/TSMagnificationFieldWatcher.h).

Checks, in a window that is never shown:
- typed, then Tab: the action is sent once, with the field as sender and the typed value;
- typed, then Return: once (AppKit sends it; the watcher adds nothing);
- typed, then another view takes the keyboard (a click elsewhere): once;
- no typing, the field only taken and left: never;
- a field prepared twice (split parts share the single window field): still once;
- in every language's TSDocument nib, the toolbar fields myScale and smyScale send their action on
  Return only (sendsActionOnEndEditing off), so that leaving them never sends it twice.

--mutations runs the same checks against broken copies of the watcher, each of which must fail.
"""
import os, re, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WATCHER = ROOT / 'Sources/Preview/TSMagnificationFieldWatcher.h'

TEST = r'''
#import <Cocoa/Cocoa.h>
#import "TSMagnificationFieldWatcher.h"

@interface Target : NSObject
@property NSInteger count;
@property NSInteger lastValue;
@property (weak) id lastSender;
@end
@implementation Target
- (void)changeScale:(id)sender { self.count++; self.lastValue = [sender integerValue]; self.lastSender = sender; }
@end

static int failures = 0;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }

static void type(NSWindow *window, NSTextField *field, NSString *text)
{
    [window makeFirstResponder:field];
    NSText *editor = [window fieldEditor:YES forObject:field];
    [editor selectAll:nil];
    [editor insertText:text];
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-10000, -10000, 300, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    NSTextField *field = [NSTextField textFieldWithString:@"100"];
    field.frame = NSMakeRect(10, 10, 60, 22);
    // As the toolbar fields in the nibs: AppKit sends the action on Return only.
    field.cell.sendsActionOnEndEditing = NO;
    NSTextField *other = [NSTextField textFieldWithString:@"x"];
    other.frame = NSMakeRect(100, 10, 60, 22);
    [window.contentView addSubview:field];
    [window.contentView addSubview:other];
    field.nextKeyView = other;
    Target *target = [Target new];
    field.target = target;
    field.action = @selector(changeScale:);
    TSApplyMagnificationFieldWhenLeft(field);
    TSApplyMagnificationFieldWhenLeft(field);  // a second part prepares the shared field again

    type(window, field, @"45");
    [[window fieldEditor:YES forObject:field] insertTab:nil];
    check(target.count == 1 && target.lastValue == 45 && target.lastSender == field, @"typed, then Tab: applied once");

    target.count = 0;
    type(window, field, @"60");
    [[window fieldEditor:YES forObject:field] insertNewline:nil];
    check(target.count == 1 && target.lastValue == 60, @"typed, then Return: applied once");
    [window makeFirstResponder:other];
    check(target.count == 1, @"leaving after Return applies nothing more");

    target.count = 0;
    type(window, field, @"80");
    [window makeFirstResponder:other];
    check(target.count == 1 && target.lastValue == 80, @"typed, then another view takes the keyboard: applied once");

    target.count = 0;
    [window makeFirstResponder:field];
    [window makeFirstResponder:other];
    check(target.count == 0, @"taken and left without typing: nothing applied");

    return failures ? 1 : 0;
}}
'''

MUTATIONS = {
    'no watching': ('[NSApp sendAction:leftField.action to:leftField.target from:leftField];', ';'),
    'Return sent twice': ('movement.integerValue == NSReturnTextMovement', 'NO'),
    'applied without typing': ('if (strongWatcher == nil || leftField == nil || !strongWatcher.typed)', 'if (strongWatcher == nil || leftField == nil)'),
}


def run(watcher_text, tmp):
    inc = tmp / 'inc'
    inc.mkdir(exist_ok=True)
    (inc / 'TSMagnificationFieldWatcher.h').write_text(watcher_text)
    (inc / 'TSZoomSteps.h').write_text((ROOT / 'Sources/Preview/TSZoomSteps.h').read_text())
    (tmp / 'test.m').write_text(TEST)
    exe = tmp / 'test'
    subprocess.run(['clang', '-fobjc-arc', '-framework', 'Cocoa', '-I', str(inc), str(tmp / 'test.m'), '-o', str(exe)], check=True)
    env = dict(os.environ)
    p = subprocess.run([str(exe)], capture_output=True, text=True, env=env, timeout=60)
    return p.returncode, p.stdout + p.stderr


def nib_fields_send_on_return_only():
    import xml.etree.ElementTree as ET
    problems, seen = [], 0
    for nib in sorted((ROOT / 'Resources/Interfaces').glob('*.lproj/TSDocument.nib/designable.nib')):
        tree = ET.parse(nib)
        ids = {e.get('id'): e for e in tree.iter() if e.get('id')}
        for outlet in tree.iter('outlet'):
            if outlet.get('property') not in ('myScale', 'smyScale'):
                continue
            field = ids.get(outlet.get('destination'))
            cell = field.find('textFieldCell') if field is not None else None
            if cell is None:
                problems.append(f'{nib.parent.parent.name}: {outlet.get("property")} has no text field cell')
                continue
            seen += 1
            if cell.get('sendsActionOnEndEditing') == 'YES':
                problems.append(f'{nib.parent.parent.name}: {outlet.get("property")} {outlet.get("destination")} sends its action on leaving')
    return seen, problems


def main():
    seen, problems = nib_fields_send_on_return_only()
    for problem in problems:
        print('FAIL:', problem)
    print(f'{seen} toolbar magnification fields in the nibs send their action on Return only')
    if problems or seen < 12:
        print('FAIL: toolbar magnification fields in the nibs')
        return 1
    text = WATCHER.read_text()
    with tempfile.TemporaryDirectory() as d:
        rc, out = run(text, Path(d))
        print(out, end='')
        if rc:
            print('FAIL: magnification field left with Tab, Return or a click')
            return 1
    if '--mutations' in sys.argv:
        for name, (old, new) in MUTATIONS.items():
            assert text.count(old) == 1, name
            with tempfile.TemporaryDirectory() as d:
                rc, out = run(text.replace(old, new), Path(d))
            if rc == 0:
                print(f'FAIL: mutation not detected: {name}')
                return 1
            print(f'mutation detected: {name}')
    print('PASS: a magnification typed in the toolbar field is applied once when the field is left with Tab, Return or a click, and never without typing')
    return 0


if __name__ == '__main__':
    sys.exit(main())
