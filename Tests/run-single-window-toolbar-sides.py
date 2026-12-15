#!/usr/bin/env python3
"""The toolbar of the window that shows the source and the Preview follows the divider between them (#74).

On macOS 26 and later the source and the Preview of the single window run under the title bar and
the toolbar. AppKit blurs one scroll view in each part of the band, and parts the band only at a
divider that the toolbar follows (NSTrackingSeparatorToolbarItem). The toolbar of the single window
gets such an item right after the source's items: in its default set, and once in a toolbar saved
without it. Earlier systems keep the toolbar as it was. Parts of the Preview side by side start below
the band, in the single window as in the Preview window.

The production helpers and methods run unchanged in a stand-in document with real toolbars in an
off-screen window. Nothing is shown on screen and no user settings are read.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

MUTATIONS = {
    'no-default': ('    [withSides insertObject: skSidesTID atIndex: TSFullSplitSidesIndex(identifiers, [SUD boolForKey: SwitchSidesKey])];\n', ''),
    'spaces-right': ('    while (index > 0 && index < identifiers.count && [identifiers[index] isEqual: NSToolbarSpaceItemIdentifier])\n        index++;\n', ''),
    'swap-ignored': ('    if (previewOnLeft) {', '    if (NO) {'),
    'always': ('    return TSDocumentWindowsUseFullSizeContent();\n}', '    return YES;\n}'),
    'inserted-twice': ('    if ([arranged isEqualToArray: identifiers])\n        return;\n', ''),
    'search-lost': ('            [TSInstalledSearchField([[document fullSplitWindow] toolbar]) setStringValue: searches[index]];\n', ''),
    'divider-keeps-group': ('            group = nil;\n            continue;', '            continue;'),
    'any-sheet': ('the alert that asks whether to save, are left alone.\n                if (! [delegate isKindOfClass: [TSDocument class]] || [(TSDocument *)delegate fullSplitWindow] != window\n                        || ! window.toolbar.customizationPaletteIsRunning)', 'the alert that asks whether to save, are left alone.\n                if (! [delegate isKindOfClass: [TSDocument class]] || [(TSDocument *)delegate fullSplitWindow] != window)'),
    'other-documents-ignored': ('&& ! [documents containsObject: delegate])', '&& NO)'),
    'sides-not-swapped': ('    [arranged addObjectsFromArray: previewOnLeft ? previewGroup : sourceGroup];', '    [arranged addObjectsFromArray: sourceGroup];'),
    'items-not-sorted': ('        group = [source containsObject: identifier] ? sourceGroup : previewGroup;', '        group = sourceGroup;'),
    'spaces-not-kept': ('            [group ?: pending addObject: identifier];\n', ''),
    'arranged-while-customizing': ('        if (! [TSFullSplitWindowsClosing() containsObject: [document fullSplitWindow]] && [[document fullSplitWindow] toolbar].customizationPaletteIsRunning)', '        if (NO)'),
    'closing-ignored': ('                            [(TSDocument *)document keepSidesInFullSplitToolbar];\n', ''),
    'closing-still-customizing': ('! [TSFullSplitWindowsClosing() containsObject: [document fullSplitWindow]] && ', ''),
    'one-closing-window': ('                [TSFullSplitWindowsClosing() addObject: window];\n', '                [TSFullSplitWindowsClosing() removeAllObjects]; [TSFullSplitWindowsClosing() addObject: window];\n'),
    'sheet-ignored': ('                    [(TSDocument *)delegate keepSidesInFullSplitToolbar];\n', ''),
    'theme-not-source': ('skShowFullPathID, TSWindowThemeToolbarID, kLaTeXPanelTID', 'skShowFullPathID, kLaTeXPanelTID'),
    'other-divider': ('splitView: sides dividerIndex: 0]', 'splitView: [[NSSplitView alloc] init] dividerIndex: 0]'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
toolbar = source_file(root, 'TSToolbarController.m').read_text()
document = source_file(root, 'TSDocument.m').read_text(encoding='latin1')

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

# Where the production code calls these, checked in the production source.
move = production_method(document, '- (void) doMove: (id)sender;')
for call in ('[self keepSidesInFullSplitToolbar];', '[self.pdfKitWindow placeSplitViewForToolbar];'):
    if move.count(call) != 1 or not move.index(call) < move.index('[self.splitController showWindow: nil];'):
        fail('the single window gets ' + call + ' before it is shown')
for gone in ('placeFullSplitBelowToolbar', 'fullSplitPlacement', 'useSourceBorders'):
    if gone in document:
        fail('the sides of the single window are no longer placed below the band, nor the border of the source changed: ' + gone)
separate = production_method(document, '- (void) doSeparateWindows: (id)sender;')
release = separate.find('[self.pdfKitWindow releaseSplitViewPlacement];')
removal = separate.find('[self.pdfKitWindow.pdfKitSplitView removeFromSuperview];')
if release < 0 or not release < removal:
    fail('the Preview split view leaves its placement in the single window before it goes back to its own window')
setup = production_method(toolbar, '- (void) setupToolbar')
if not setup.index('TSSetToolbarKeepingFrame((NSWindow *)[self fullSplitWindow], [self makeToolbar: kFullWindowToolbarIdentifier],') \
        < setup.index('[self keepSidesInFullSplitToolbar];'):
    fail('setupToolbar gives a saved toolbar of the single window the item once the toolbar is attached')
if 'skSidesTID' in production_method(toolbar, '- (NSArray *) toolbarAllowedItemIdentifiers:'):
    fail('the item is not offered in the customization sheet')

constants = span(toolbar, 'static NSString* \tkSourceToolbarIdentifier', 'kHtmlSearchTID              = @"HtmlSearch";')
sides = span(toolbar, 'static BOOL TSFullSplitToolbarFollowsSides(void)', '    return arranged;\n}')
sheet_end = span(toolbar, 'static NSArray<TSDocument *> *TSFullSplitDocumentsSharing(TSDocument *document, NSToolbar *toolbar)', '            }];\n    });\n}')
item_for = production_method(toolbar, '- (NSToolbarItem *) toolbar: (NSToolbar *)toolbar itemForItemIdentifier:')
branch = span(toolbar, '    if ([itemIdent isEqual: skSidesTID]) {', 'splitView: sides dividerIndex: 0];\n    }\n')
if item_for.count(branch) != 1:
    fail('itemForItemIdentifier makes the item')
# The lists of the image window's toolbar, which the default sets name.
image_lists = span(toolbar, 'static NSArray *TSImageToolbarAllowedItems(void)', '             NSToolbarFlexibleSpaceItemIdentifier, NSToolbarPrintItemIdentifier];\n}')
methods = '\n'.join(method(toolbar, s) for s in (
    '- (NSArray *) toolbarDefaultItemIdentifiers:', '- (void) keepSidesInFullSplitToolbar',
    '- (NSArray *) defaultItemIdentifiersOfToolbar:'))

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewLayout.h"
#import "TSPreviewAppearance.h"
#import "TSWindowTheme.h"
#import "MemoryDefaults.h"
#define MITSU_PDF 1
static NSUserDefaults *defaults;
#define SUD defaults
static NSString *SwitchSidesKey = @"SwitchSides";
static BOOL fullSize = YES;
static int layoutUpdates, separatorPlacements;
static BOOL TSDocumentWindowsUseFullSizeContent(void) { return fullSize; }
// The line at the divider is placed again after the toolbar is put together again
// (Tests/run-single-window-band-edge.py checks where it goes).
static NSWindow *placedFor;
static void TSAlignToolbarSeparatorsSoon(NSWindow *window) { separatorPlacements++; placedFor = window; }
CONSTANTS
SIDES
@interface TSDocument : NSObject <NSToolbarDelegate> { @public NSView *leftView; NSWindow *window; NSWindow *fullSplitWindow; NSSearchField *myFullSearchField; }
- (NSWindow *)fullSplitWindow;
- (void)keepSidesInFullSplitToolbar;
- (void)updatePreviewLayoutControls;
@end
// A toolbar whose customization sheet can be said to be open.
@interface CustomizingToolbar : NSToolbar
@property BOOL customizing;
@end
@implementation CustomizingToolbar
- (BOOL)customizationPaletteIsRunning { return self.customizing; }
@end
SHEETEND
@implementation TSDocument
- (BOOL)sharingExists { return YES; }
- (NSWindow *)fullSplitWindow { return window; }
- (void)updatePreviewLayoutControls { layoutUpdates++; }
METHODS
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)itemIdent willBeInsertedIntoToolbar:(BOOL)inserted
{
BRANCH    if ([itemIdent isEqual:skSearchTID]) {
        // As the production item: a new field each time, which becomes the document's search field.
        NSSearchToolbarItem *search = [[NSSearchToolbarItem alloc] initWithItemIdentifier:itemIdent];
        myFullSearchField = search.searchField;
        return search;
    }
    return [[NSToolbarItem alloc] initWithItemIdentifier:itemIdent];
}
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarDefaultItemIdentifiers:toolbar]; }
@end
static int checks;
static void check(BOOL ok, NSString *message) { checks++; if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); } }
static NSUInteger count(NSArray *list, NSString *ident) { return [list indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) { return [o isEqual:ident]; }].count; }
static NSArray *identifiers(NSToolbar *bar) { return [bar.items valueForKey:@"itemIdentifier"]; }
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        defaults = [TSMemoryDefaults new];
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1500, 600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:w.contentView.bounds];
        split.vertical = YES;
        NSView *left = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 600)], *right = [[NSView alloc] initWithFrame:NSMakeRect(709, 0, 791, 600)];
        [split addSubview:left]; [split addSubview:right]; [w.contentView addSubview:split];
        TSDocument *d = [TSDocument new];
        d->leftView = left; d->window = w; d->fullSplitWindow = w;

        // Where the item goes in a list of items.
        NSArray *source = @[skTypesetTID, skProgramTID, kSplitID, NSToolbarSpaceItemIdentifier, NSToolbarSpaceItemIdentifier, kPreviousPageButtonKKTID, NSToolbarFlexibleSpaceItemIdentifier, skSearchTID];
        check(TSFullSplitSidesIndex(source, NO) == 5, @"after the source's items and the spaces that follow them");
        NSArray *swapped = @[kPreviousPageButtonKKTID, skSearchTID, NSToolbarSpaceItemIdentifier, skTypesetTID, skMacrosTID, kSplitID];
        check(TSFullSplitSidesIndex(swapped, YES) == 3, @"with the Preview on the left, before the first of the source's items");
        check(TSFullSplitSidesIndex(@[kPreviousPageButtonKKTID, skSearchTID], NO) == 0, @"without items of the source, at the start");
        check(TSFullSplitSidesIndex(@[kPreviousPageButtonKKTID, skSearchTID], YES) == 2, @"without items of the source and the Preview on the left, at the end");
        check(TSFullSplitSidesIndex(@[skTypesetTID, kPreviousPageButtonKKTID, skMacrosTID, NSToolbarSpaceItemIdentifier], NO) == 4, @"after the last item of the source");
        check(TSFullSplitSidesIndex(@[skTypesetTID, TSWindowThemeToolbarID, kPreviousPageButtonKKTID], NO) == 2, @"the Theme item is one of the source's (Issue #84)");

        // The default sets.
        NSToolbar *full = [[NSToolbar alloc] initWithIdentifier:kFullWindowToolbarIdentifier];
        NSToolbar *preview = [[NSToolbar alloc] initWithIdentifier:kPDFKitToolbarIdentifier];
        for (NSNumber *switched in @[@NO, @YES]) {
            [defaults setBool:switched.boolValue forKey:SwitchSidesKey];
            NSArray *standard = [d toolbarDefaultItemIdentifiers:full];
            check(count(standard, skSidesTID) == 1, @"the single window's default set follows the divider once");
            NSUInteger at = [standard indexOfObject:skSidesTID];
            if (switched.boolValue)
                check([standard[at + 1] isEqual:skTypesetTID] && [standard[at - 1] isEqual:NSToolbarSpaceItemIdentifier], @"with the Preview on the left the source's items follow the divider");
            else
                check([standard[at - 1] isEqual:NSToolbarSpaceItemIdentifier] && [standard[at + 1] isEqual:kPreviousPageButtonKKTID], @"the Preview's items follow the divider");
            check(count([d toolbarDefaultItemIdentifiers:preview], skSidesTID) == 0, @"the Preview window's toolbar does not follow it");
        }
        [defaults setBool:NO forKey:SwitchSidesKey];
        fullSize = NO;
        check(count([d toolbarDefaultItemIdentifiers:full], skSidesTID) == 0, @"before macOS 26 the default set is as it was");
        check([d toolbar:full itemForItemIdentifier:skSidesTID willBeInsertedIntoToolbar:YES] == nil, @"before macOS 26 there is no such item");
        fullSize = YES;

        // The item follows the divider between the two sides.
        NSToolbarItem *item = [d toolbar:full itemForItemIdentifier:skSidesTID willBeInsertedIntoToolbar:YES];
        check([item isKindOfClass:[NSTrackingSeparatorToolbarItem class]], @"the item follows a divider");
        NSTrackingSeparatorToolbarItem *separator = (NSTrackingSeparatorToolbarItem *)item;
        check(separator.splitView == split && separator.dividerIndex == 0, @"the divider between the source and the Preview");

        // A toolbar saved without the item gets it once, at its place.
        CustomizingToolbar *saved = [[CustomizingToolbar alloc] initWithIdentifier:[NSString stringWithFormat:@"saved-%d", getpid()]];
        saved.delegate = d;
        w.toolbar = saved;
        for (NSString *ident in source)
            [saved insertItemWithItemIdentifier:ident atIndex:saved.items.count];
        fullSize = NO;
        [d keepSidesInFullSplitToolbar];
        check(count(identifiers(saved), skSidesTID) == 0, @"before macOS 26 a saved toolbar stays as it was");
        fullSize = YES;
        [d keepSidesInFullSplitToolbar];
        check(count(identifiers(saved), skSidesTID) == 1 && [identifiers(saved) indexOfObject:skSidesTID] == 5, @"a saved toolbar gets the item after the source's items");
        [d keepSidesInFullSplitToolbar];
        check(count(identifiers(saved), skSidesTID) == 1, @"and only once");
        [saved removeItemAtIndex:[identifiers(saved) indexOfObject:skSidesTID]];
        [d keepSidesInFullSplitToolbar];
        check(count(identifiers(saved), skSidesTID) == 1, @"a toolbar that lost the item gets it back");
        check(separatorPlacements == 2 && placedFor == w, @"the line at the divider is placed again once the item is in (#93)");
        separatorPlacements = 0;

        // The source and the Preview change sides: the groups of items before and after the divider change places.
        NSArray *before = identifiers(saved);
        NSUInteger at = [before indexOfObject:skSidesTID];
        NSArray *sourceGroup = [before subarrayWithRange:NSMakeRange(0, at)], *previewGroup = [before subarrayWithRange:NSMakeRange(at + 1, before.count - at - 1)];
        d->myFullSearchField.stringValue = @"theorem";
        [defaults setBool:YES forKey:SwitchSidesKey];
        [d keepSidesInFullSplitToolbar];
        check([d->myFullSearchField.stringValue isEqual:@"theorem"], @"the search field keeps what was typed in it");
        NSMutableArray *expected = [previewGroup mutableCopy]; [expected addObject:skSidesTID]; [expected addObjectsFromArray:sourceGroup];
        check([identifiers(saved) isEqual:expected], @"with the Preview on the left the Preview's items come first, each group in its own order");
        check(layoutUpdates == 1, @"the layout items show the Preview's state again");
        check(separatorPlacements == 1 && placedFor == w, @"the line at the divider is placed again in the single window (#93)");
        [d keepSidesInFullSplitToolbar];
        check([identifiers(saved) isEqual:expected] && layoutUpdates == 1, @"and they stay so");
        [defaults setBool:NO forKey:SwitchSidesKey];
        [d keepSidesInFullSplitToolbar];
        check([identifiers(saved) isEqual:before], @"back on the right, the Preview's items follow the divider again");
        // The default sets are already in order.
        for (NSNumber *switched in @[@NO, @YES]) {
            [defaults setBool:switched.boolValue forKey:SwitchSidesKey];
            NSArray *standard = [d toolbarDefaultItemIdentifiers:full];
            check([TSFullSplitArrangedItems(standard, switched.boolValue) isEqual:standard], @"the default set keeps its order");
        }
        [defaults setBool:NO forKey:SwitchSidesKey];

        // Items put on the other side, or the divider moved to an end, go back to their sides.
        NSArray *(^arrange)(NSArray *) = ^NSArray *(NSArray *list) {
            while (saved.items.count > 0) [saved removeItemAtIndex:saved.items.count - 1];
            for (NSString *ident in list) [saved insertItemWithItemIdentifier:ident atIndex:saved.items.count];
            [d keepSidesInFullSplitToolbar];
            return identifiers(saved);
        };
        NSArray *broken = @[skTypesetTID, skProgramTID, kSplitID, kPreviousPageButtonKKTID, NSToolbarFlexibleSpaceItemIdentifier, skSearchTID,
                            NSToolbarSpaceItemIdentifier, NSToolbarSpaceItemIdentifier, skSidesTID];
        NSArray *fixed = @[skTypesetTID, skProgramTID, kSplitID, skSidesTID, kPreviousPageButtonKKTID, NSToolbarFlexibleSpaceItemIdentifier, skSearchTID,
                           NSToolbarSpaceItemIdentifier, NSToolbarSpaceItemIdentifier];
        check([arrange(broken) isEqual:fixed], @"a divider moved to the end goes back after the source's items, the Preview's items after it");
        check([arrange(@[skSidesTID, skTypesetTID, kPreviousPageButtonKKTID]) isEqual:(@[skTypesetTID, skSidesTID, kPreviousPageButtonKKTID])],
              @"a divider moved to the start goes back too");
        check([arrange(@[skTypesetTID, skSearchTID, NSToolbarSpaceItemIdentifier, skMacrosTID, skSidesTID, kPreviousPageButtonKKTID, kSplitID])
               isEqual:(@[skTypesetTID, skMacrosTID, kSplitID, skSidesTID, skSearchTID, NSToolbarSpaceItemIdentifier, kPreviousPageButtonKKTID])],
              @"an item on the other side goes to its own side, each group in its order, a space with the item before it");
        check([arrange(@[NSToolbarSpaceItemIdentifier, kPreviousPageButtonKKTID, skTypesetTID, skSidesTID])
               isEqual:(@[skTypesetTID, skSidesTID, NSToolbarSpaceItemIdentifier, kPreviousPageButtonKKTID])],
              @"a space at the start goes with the item after it");
        NSArray *noPreview = @[skTypesetTID, skMacrosTID, NSToolbarSpaceItemIdentifier, skSidesTID];
        check([arrange(noPreview) isEqual:noPreview], @"a side without items is kept");
        NSArray *noSource = @[skSidesTID, kPreviousPageButtonKKTID, skSearchTID];
        check([arrange(noSource) isEqual:noSource], @"the other side without items is kept");
        check([arrange(@[skSidesTID]) isEqual:@[skSidesTID]], @"a toolbar with only the item is kept");
        [defaults setBool:YES forKey:SwitchSidesKey];
        check([arrange(@[skTypesetTID, kPreviousPageButtonKKTID, skSidesTID, skMacrosTID, skSearchTID])
               isEqual:(@[kPreviousPageButtonKKTID, skSearchTID, skSidesTID, skTypesetTID, skMacrosTID])],
              @"with the Preview on the left, the Preview's items come before the divider and the source's after it");
        [defaults setBool:NO forKey:SwitchSidesKey];

        // Arranging the items again leaves them as they are, and each item is on its own side.
        NSArray *alphabet = @[skTypesetTID, TSWindowThemeToolbarID, skSearchTID, kPreviousPageButtonKKTID,
                              NSToolbarSpaceItemIdentifier, NSToolbarFlexibleSpaceItemIdentifier, skSidesTID];
        NSSet *sourceSet = TSFullSplitSourceItems();
        NSMutableArray *lists = [NSMutableArray arrayWithObject:@[]];
        for (int length = 1; length <= 5; length++) {
            NSMutableArray *longer = [NSMutableArray array];
            for (NSArray *list in lists) {
                if (list.count != length - 1) continue;
                for (NSString *ident in alphabet) {
                    if (![ident hasPrefix:@"NSToolbar"] && [list containsObject:ident]) continue;
                    [longer addObject:[list arrayByAddingObject:ident]];
                }
            }
            [lists addObjectsFromArray:longer];
        }
        int arrangedLists = 0;
        for (NSArray *list in lists) for (NSNumber *switched in @[@NO, @YES]) {
            BOOL left = switched.boolValue;
            NSArray *once = TSFullSplitArrangedItems(list, left);
            if (![TSFullSplitArrangedItems(once, left) isEqual:once]) { fprintf(stderr, "%s\n", [list description].UTF8String); check(NO, @"arranging the items again leaves them as they are"); }
            NSUInteger at = [once indexOfObject:skSidesTID];
            for (NSUInteger i = 0; i < once.count; i++) {
                if ([once[i] hasPrefix:@"NSToolbar"] || i == at) continue;
                BOOL before = i < at, isSource = [sourceSet containsObject:once[i]];
                check(before == (isSource != left), @"each item is on its own side");
            }
            arrangedLists++;
        }
        check(arrangedLists > 10000, @"all short lists were arranged");
        // The case of the first audit: a space before an item of the Preview stays with it after the divider.
        NSArray *spaced = @[NSToolbarSpaceItemIdentifier, skSearchTID, TSWindowThemeToolbarID, skSidesTID];
        check([TSFullSplitArrangedItems(spaced, NO) isEqual:(@[TSWindowThemeToolbarID, skSidesTID, NSToolbarSpaceItemIdentifier, skSearchTID])],
              @"a space right after the divider goes with the item after it");

        // While the customization sheet is open nothing moves; when it closes the items go back.
        arrange(fixed);
        saved.customizing = YES;
        check([arrange(broken) isEqual:broken], @"items stay where they are put while the customization sheet is open");
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidEndSheetNotification object:w];
        saved.customizing = NO;
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        check([identifiers(saved) isEqual:fixed], @"when the customization sheet closes the items go back to their sides");
        NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        saved.customizing = YES;
        arrange(broken);
        saved.customizing = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidEndSheetNotification object:other];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        check([identifiers(saved) isEqual:broken], @"a sheet of another window leaves the single window's toolbar alone");
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidEndSheetNotification object:w];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        check([identifiers(saved) isEqual:broken], @"another sheet of the single window, such as the alert that asks whether to save, leaves it alone");

        // A second single window shows a toolbar with the same identifier, which AppKit keeps like the first.
        NSWindow *w2 = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1500, 600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
        NSSplitView *split2 = [[NSSplitView alloc] initWithFrame:w2.contentView.bounds];
        split2.vertical = YES;
        NSView *left2 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 600)], *right2 = [[NSView alloc] initWithFrame:NSMakeRect(709, 0, 791, 600)];
        [split2 addSubview:left2]; [split2 addSubview:right2]; [w2.contentView addSubview:split2];
        TSDocument *d2 = [TSDocument new];
        d2->leftView = left2; d2->window = w2; d2->fullSplitWindow = w2;
        CustomizingToolbar *saved2 = [[CustomizingToolbar alloc] initWithIdentifier:saved.identifier];
        saved2.delegate = d2;
        w2.toolbar = saved2;
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        check([identifiers(saved2) isEqual:broken], @"the second window shows the same items");
        NSSearchField *(^field)(NSToolbar *) = ^NSSearchField *(NSToolbar *bar) {
            for (NSToolbarItem *i in bar.items) if ([i isKindOfClass:[NSSearchToolbarItem class]]) return ((NSSearchToolbarItem *)i).searchField;
            return nil;
        };
        field(saved).stringValue = @"alpha";
        field(saved2).stringValue = @"bravo";
        check(field(saved) != field(saved2), @"each window has its own search field");
        saved2.customizing = YES;
        [d keepSidesInFullSplitToolbar];
        check([identifiers(saved) isEqual:broken], @"nothing moves while the toolbar of another single window is being customized");
        saved2.customizing = NO;
        int updatesBefore = layoutUpdates;
        [d keepSidesInFullSplitToolbar];
        check([identifiers(saved) isEqual:fixed] && [identifiers(saved2) isEqual:fixed], @"both windows show the items on their sides");
        check([field(saved).stringValue isEqual:@"alpha"] && [field(saved2).stringValue isEqual:@"bravo"], @"each window keeps what was typed in its search field");
        check(layoutUpdates == updatesBefore + 2, @"the layout items of both windows show their Previews' states again");

        // Single windows closed with their customization sheets open, for instance by a script, one after the other
        // before the main queue runs: the window left puts its items back.
        NSWindow *w3 = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1500, 600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
        NSSplitView *split3 = [[NSSplitView alloc] initWithFrame:w3.contentView.bounds];
        split3.vertical = YES;
        NSView *left3 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 600)], *right3 = [[NSView alloc] initWithFrame:NSMakeRect(709, 0, 791, 600)];
        [split3 addSubview:left3]; [split3 addSubview:right3]; [w3.contentView addSubview:split3];
        TSDocument *d3 = [TSDocument new];
        d3->leftView = left3; d3->window = w3; d3->fullSplitWindow = w3;
        CustomizingToolbar *saved3 = [[CustomizingToolbar alloc] initWithIdentifier:saved.identifier];
        saved3.delegate = d3;
        w3.toolbar = saved3;
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        saved.customizing = YES;
        saved2.customizing = YES;
        while (saved.items.count > 0) [saved removeItemAtIndex:saved.items.count - 1];
        for (NSString *ident in broken) [saved insertItemWithItemIdentifier:ident atIndex:saved.items.count];
        check([identifiers(saved3) isEqual:broken], @"the third window shows the items as they were put");
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowWillCloseNotification object:w];
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowWillCloseNotification object:w2];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        check([identifiers(saved3) isEqual:fixed], @"when two windows close while their toolbars are being customized, the window left puts its items back");
        printf("%d checks\n", checks);
    }
    return 0;
}
'''
program = program.replace('CONSTANTS', constants).replace('SIDES', sides).replace('METHODS', image_lists + '\n' + methods).replace('SHEETEND', sheet_end).replace('BRANCH', branch)
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert program.count(old) == 1, args.mutation
    program = program.replace(old, new)
else:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='texshop-single-sides-') as directory:
    source = Path(directory) / 'test.m'
    source.write_text(program)
    binary = Path(directory) / 'test'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-w', *include_args(root), '-I' + str(root / 'Tests'),
                    '-framework', 'Cocoa', str(source), '-o', str(binary)], check=True)
    home = Path(directory) / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    subprocess.run([str(binary)], check=True, timeout=60, env={**os.environ, 'CFFIXED_USER_HOME': str(home)})
print('PASS run-single-window-toolbar-sides')
