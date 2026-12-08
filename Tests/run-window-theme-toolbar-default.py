#!/usr/bin/env python3
"""The Theme item is in the source's toolbars by default from 6.00 on (Issue #84).

The source window's toolbar and that of the window that shows the source and the Preview list the Theme item in their
default sets, on the source's side. A toolbar of either saved before gets the item once, after the Split item of the
source (or after the source's last item); the key that remembers this is per toolbar, so a user who takes the item out
afterwards keeps the toolbar without it. The Preview, image and HTML toolbars are left alone.

The production helpers and methods of TSToolbarController.m run unchanged on a stand-in document with real toolbars in
off-screen windows that are never shown, with in-memory defaults (TSMemoryDefaults) and a private HOME and TMPDIR.

--mutation NAME breaks a production line, and the checks must fail.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

MUTATIONS = {
    # The key is not looked at: a toolbar the user took the item out of gets it again.
    'key-ignored': ('    if ([SUD boolForKey: key])\n        return;\n    NSArray<NSString *> *identifiers = [toolbar.items valueForKey: @"itemIdentifier"];\n    if (! [identifiers containsObject: TSWindowThemeToolbarID]) {',
                    '    NSArray<NSString *> *identifiers = [toolbar.items valueForKey: @"itemIdentifier"];\n    if (! [identifiers containsObject: TSWindowThemeToolbarID]) {'),
    # One key for all toolbars: the second toolbar never gets the item.
    'key-shared': ('[@"TSWindowThemeToolbarInstalled-" stringByAppendingString: toolbar.identifier]', '@"TSWindowThemeToolbarInstalled"'),
    # A toolbar that already has the item gets a second one.
    'inserted-twice': ('    if (! [identifiers containsObject: TSWindowThemeToolbarID]) {\n        NSUInteger index = TSWindowThemeToolbarIndex', '    if (YES) {\n        NSUInteger index = TSWindowThemeToolbarIndex'),
    # Without the Split item the single window's item goes among the Preview's items.
    'preview-side': ('    if (index != NSNotFound)\n        return index;\n    return previewOnLeft ? identifiers.count : 0;', '    return identifiers.count;'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
toolbar = source_file(root, 'TSToolbarController.m').read_text()

def fail(message):
    print('FAIL:', message, file=sys.stderr)
    sys.exit(1)

fragments = []
def method(source, signature):
    fragment = production_method(source, signature)
    fragments.append(('complete method:' + signature, source, fragment))
    return fragment
def span(source, first, last):
    start = source.index(first); end = source.index(last, start) + len(last)
    fragment = source[start:end]
    fragments.append(('statements:' + first, source, fragment))
    return fragment

# setupToolbar gives the item once to the two toolbars of the source, after the single window's items were put on
# their sides, and to no other toolbar.
setup = production_method(toolbar, '- (void) setupToolbar')
calls = ['[self installWindowThemeToolbarItemOnce: [[self textWindow] toolbar]];', '[self installWindowThemeToolbarItemOnce: [[self fullSplitWindow] toolbar]];']
if setup.count('installWindowThemeToolbarItemOnce') != 2 or any(setup.count(c) != 1 for c in calls):
    fail('setupToolbar gives the Theme item once to the source window and the single window only')
if not setup.index('[self keepSidesInFullSplitToolbar];') < setup.index(calls[1]):
    fail('the Theme item is given after the single window\'s items are on their sides')

constants = span(toolbar, 'static NSString* \tkSourceToolbarIdentifier', 'kHtmlSearchTID              = @"HtmlSearch";')
sides = span(toolbar, 'static BOOL TSFullSplitToolbarFollowsSides(void)', '    return index;\n}')
theme_index = span(toolbar, 'static NSUInteger TSWindowThemeToolbarIndex(', '    return previewOnLeft ? identifiers.count : 0;\n}')
image_lists = span(toolbar, 'static NSArray *TSImageToolbarAllowedItems(void)', '             NSToolbarFlexibleSpaceItemIdentifier, NSToolbarPrintItemIdentifier];\n}')
methods = '\n'.join(method(toolbar, s) for s in (
    '- (NSArray *) toolbarDefaultItemIdentifiers:', '- (NSArray *) defaultItemIdentifiersOfToolbar:',
    '- (void) installWindowThemeToolbarItemOnce:'))

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewLayout.h"
#import "TSPreviewAppearance.h"
#import "TSWindowTheme.h"
#define MITSU_PDF 1
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *SwitchSidesKey = @"SwitchSides";
static BOOL sharing;
static BOOL TSDocumentWindowsUseFullSizeContent(void) { return YES; }
CONSTANTS
SIDES
THEME_INDEX
@interface TSDocument : NSObject <NSToolbarDelegate>
@end
@implementation TSDocument
- (BOOL)sharingExists { return sharing; }
METHODS
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)itemIdent willBeInsertedIntoToolbar:(BOOL)inserted
{
    return [[NSToolbarItem alloc] initWithItemIdentifier:itemIdent];
}
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    NSMutableArray *all = [[self toolbarDefaultItemIdentifiers:toolbar] mutableCopy];
    for (NSString *ident in @[TSWindowThemeToolbarID, kSplitID, kTypesetTID, kProgramTID, skTypesetTID, skMacrosTID, skSearchTID, skSidesTID,
                             kPreviousPageButtonKKTID, NSToolbarFlexibleSpaceItemIdentifier, NSToolbarSpaceItemIdentifier])
        if (![all containsObject:ident]) [all addObject:ident];
    return all;
}
@end
static int checks, failures;
static void check(BOOL ok, NSString *message) { checks++; if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", message.UTF8String); } }
static NSUInteger count(NSArray *list, NSString *ident) { return [list indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) { return [o isEqual:ident]; }].count; }
static NSArray *identifiers(NSToolbar *bar) { return [bar.items valueForKey:@"itemIdentifier"]; }
static NSMutableArray *windows;
// A toolbar as AppKit has it after reading a saved configuration (or the default set), in an off-screen window.
static NSToolbar *Toolbar(TSDocument *d, NSString *identifier, NSArray *items) {
    NSToolbar *bar = [[NSToolbar alloc] initWithIdentifier:identifier];
    bar.delegate = d;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1500, 400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    w.toolbar = bar;
    [windows addObject:w];
    while (bar.items.count) [bar removeItemAtIndex:0];
    for (NSString *ident in items) [bar insertItemWithItemIdentifier:ident atIndex:bar.items.count];
    return bar;
}
static void Forget(NSToolbar *bar) { for (NSWindow *w in windows) if (w.toolbar == bar) w.toolbar = nil; }
static NSString *Key(NSString *identifier) { return [@"TSWindowThemeToolbarInstalled-" stringByAppendingString:identifier]; }

int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        windows = [NSMutableArray array];
        TSDocument *d = [TSDocument new];

        // The default sets: the two toolbars of the source have the item once, on the source's side.
        for (NSNumber *withSharing in @[@NO, @YES]) {
            sharing = withSharing.boolValue;
            NSToolbar *source = [[NSToolbar alloc] initWithIdentifier:kSourceToolbarIdentifier];
            NSArray *standard = [d toolbarDefaultItemIdentifiers:source];
            check(count(standard, TSWindowThemeToolbarID) == 1 && [standard indexOfObject:TSWindowThemeToolbarID] == [standard indexOfObject:kSplitID] + 1,
                  @"the source toolbar's default set has the Theme item after the Split item");
            NSToolbar *full = [[NSToolbar alloc] initWithIdentifier:kFullWindowToolbarIdentifier];
            for (NSNumber *switched in @[@NO, @YES]) {
                [SUD setBool:switched.boolValue forKey:SwitchSidesKey];
                NSArray *combined = [d toolbarDefaultItemIdentifiers:full];
                NSUInteger theme = [combined indexOfObject:TSWindowThemeToolbarID], divider = [combined indexOfObject:skSidesTID];
                check(count(combined, TSWindowThemeToolbarID) == 1 && divider != NSNotFound, @"the single window's default set has the Theme item once");
                check(switched.boolValue ? theme > divider : theme < divider, @"on the source's side of the divider");
                check([combined[theme - 1] isEqual:kSplitID], @"after the Split item of the source");
            }
            [SUD setBool:NO forKey:SwitchSidesKey];
            for (NSString *other in @[kPDFKitToolbarIdentifier, kPDFToolbarIdentifier, kHtmlWindowToolbarIdentifier])
                check(count([d toolbarDefaultItemIdentifiers:[[NSToolbar alloc] initWithIdentifier:other]], TSWindowThemeToolbarID) == 0,
                      [NSString stringWithFormat:@"the %@ is left alone", other]);
        }
        sharing = NO;

        // A new user: the toolbars start from the default sets, and keep the item once.
        NSToolbar *source = Toolbar(d, kSourceToolbarIdentifier, [d toolbarDefaultItemIdentifiers:[[NSToolbar alloc] initWithIdentifier:kSourceToolbarIdentifier]]);
        [d installWindowThemeToolbarItemOnce:source];
        check(count(identifiers(source), TSWindowThemeToolbarID) == 1 && [SUD boolForKey:Key(kSourceToolbarIdentifier)], @"a new user has the item once in the source toolbar");
        Forget(source);
        [SUD removeObjectForKey:Key(kSourceToolbarIdentifier)];

        // A source toolbar saved before 6.00 gets the item once, after the Split item.
        source = Toolbar(d, kSourceToolbarIdentifier, @[kTypesetTID, kProgramTID, NSToolbarFlexibleSpaceItemIdentifier, kSplitID, NSToolbarSpaceItemIdentifier]);
        [d installWindowThemeToolbarItemOnce:source];
        check([identifiers(source) isEqual:(@[kTypesetTID, kProgramTID, NSToolbarFlexibleSpaceItemIdentifier, kSplitID, TSWindowThemeToolbarID, NSToolbarSpaceItemIdentifier])],
              [NSString stringWithFormat:@"a saved source toolbar gets the item after Split: %@", identifiers(source)]);
        check([SUD boolForKey:Key(kSourceToolbarIdentifier)], @"and remembers it for the source toolbar");
        [d installWindowThemeToolbarItemOnce:source];
        check(count(identifiers(source), TSWindowThemeToolbarID) == 1, @"only once");
        [source removeItemAtIndex:[identifiers(source) indexOfObject:TSWindowThemeToolbarID]];
        [d installWindowThemeToolbarItemOnce:source];
        check(count(identifiers(source), TSWindowThemeToolbarID) == 0, @"a toolbar the user took the item out of keeps without it");
        Forget(source);

        // The key is per toolbar: the single window's saved toolbar still gets the item, on the source's side.
        NSArray *saved = @[skTypesetTID, skMacrosTID, NSToolbarSpaceItemIdentifier, skSidesTID, kPreviousPageButtonKKTID, NSToolbarFlexibleSpaceItemIdentifier, skSearchTID];
        NSToolbar *full = Toolbar(d, kFullWindowToolbarIdentifier, saved);
        [d installWindowThemeToolbarItemOnce:full];
        NSArray *now = identifiers(full);
        check(count(now, TSWindowThemeToolbarID) == 1 && [now indexOfObject:TSWindowThemeToolbarID] == 2,
              [NSString stringWithFormat:@"the single window's saved toolbar without Split gets the item after the source's last item: %@", now]);
        check([SUD boolForKey:Key(kFullWindowToolbarIdentifier)], @"and remembers it for that toolbar");
        Forget(full);
        [SUD removeObjectForKey:Key(kFullWindowToolbarIdentifier)];

        // The single window with the Preview on the left and no item of the source: at the end, on the source's side.
        [SUD setBool:YES forKey:SwitchSidesKey];
        full = Toolbar(d, kFullWindowToolbarIdentifier, @[kPreviousPageButtonKKTID, skSearchTID, skSidesTID]);
        [d installWindowThemeToolbarItemOnce:full];
        check([identifiers(full) isEqual:(@[kPreviousPageButtonKKTID, skSearchTID, skSidesTID, TSWindowThemeToolbarID])],
              [NSString stringWithFormat:@"with the Preview on the left, after the divider: %@", identifiers(full)]);
        Forget(full);
        [SUD removeObjectForKey:Key(kFullWindowToolbarIdentifier)];
        [SUD setBool:NO forKey:SwitchSidesKey];
        full = Toolbar(d, kFullWindowToolbarIdentifier, @[kPreviousPageButtonKKTID, skSidesTID, skSearchTID]);
        [d installWindowThemeToolbarItemOnce:full];
        check([identifiers(full) indexOfObject:TSWindowThemeToolbarID] == 0, @"with the source on the left and no item of it, at the start");
        Forget(full);

        // A toolbar that already has the item is not given another.
        [SUD removeObjectForKey:Key(kFullWindowToolbarIdentifier)];
        full = Toolbar(d, kFullWindowToolbarIdentifier, @[skTypesetTID, kSplitID, TSWindowThemeToolbarID, skSidesTID]);
        [d installWindowThemeToolbarItemOnce:full];
        check(count(identifiers(full), TSWindowThemeToolbarID) == 1 && [SUD boolForKey:Key(kFullWindowToolbarIdentifier)], @"a toolbar that has the item keeps one");
        Forget(full);

        printf("%d checks\n", checks);
        if (failures) return 1;
    }
    return 0;
}
'''
program = program.replace('CONSTANTS', constants).replace('SIDES', sides).replace('THEME_INDEX', theme_index).replace('METHODS', image_lists + '\n' + methods)
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert program.count(old) == 1, args.mutation
    program = program.replace(old, new)
else:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='texshop-theme-toolbar-') as directory:
    source = Path(directory) / 'test.m'
    source.write_text(program)
    binary = Path(directory) / 'test'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-w', *include_args(root), '-I' + str(root / 'Tests'),
                    '-framework', 'Cocoa', str(source), '-o', str(binary)], check=True)
    rc = subprocess.run([str(binary)], timeout=60, env={'HOME': directory, 'TMPDIR': directory, 'CFFIXED_USER_HOME': directory, 'PATH': '/usr/bin:/bin'}).returncode
if args.mutation:
    print(f'mutation {args.mutation}: ' + ('detected' if rc else 'NOT detected'))
    sys.exit(0 if rc else 1)
if rc:
    sys.exit(rc)
print('PASS run-window-theme-toolbar-default')
