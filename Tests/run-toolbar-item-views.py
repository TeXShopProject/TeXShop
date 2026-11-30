#!/usr/bin/env python3
"""The toolbar items made from views of the document nib keep their views in every language.

The Scale item of the single window ("MagnificationSplit") is not in any default set, so the
Customize Toolbar sheet is the first to take its view. The sheet left the view with no size, and the
toolbar takes the size of the view when the item gets it: put into the toolbar from the sheet, the
item showed only its empty glass, with no field and no arrows (RC6 real-device check). The production
helpers that give an item its view now keep the size a box first had through constraints of its own,
and give any view back that size when it has none.

The test checks, with the production helpers and the compiled TSDocument nib of each of the 12
languages, in a process that shows nothing on screen:
- every view of a toolbar item in the nib (Go to Page and Scale, of the Preview window, the single
  window and the old PDF window) has its field, its arrows and its labels, with a real size;
- every label fits its text, and the single window shows the same words as the Preview window
  (the Japanese single window once said only "率" for "倍率");
- a box keeps its first size through two constraints of its own, made once; a button, which has a
  size of its own, gets none;
- an item made again after the sheet has taken the size of its view gets the view at its first size,
  through both helpers; a view first met with no size is not remembered.
Each rule is broken in turn in the production source or in a compiled nib, and the test must notice.

The whole toolbar of each window, with every item put in through the sheet, is checked on a real
machine with an isolated copy of the app (TeXShop-audit, ツールバー項目総点検).
"""
import argparse, os, plistlib, re, shutil, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args

MUTATIONS = {
    'no-restore': ('    TSKeepToolbarViewSize(customView);\n    [toolbarItem setView: customView];\n    /*', '    [toolbarItem setView: customView];\n    /*'),
    'no-restore-plain': ('\tTSKeepToolbarViewSize(customView);\n\t[toolbarItem setView: customView];\n    if (atLeastMonterey)', '\t[toolbarItem setView: customView];\n    if (atLeastMonterey)'),
    'zero-remembered': ('        if (size.width <= 0 || size.height <= 0)\n            return;\n        objc_setAssociatedObject', '        objc_setAssociatedObject'),
    'no-constraints': ('        if (own.width == NSViewNoIntrinsicMetric && own.height', '        if (NO && own.width == NSViewNoIntrinsicMetric && own.height'),
    'constraints-for-all': ('        if (own.width == NSViewNoIntrinsicMetric && own.height == NSViewNoIntrinsicMetric)', '        if (YES)'),
    'restore-always': ('    if (size.width <= 0 || size.height <= 0)\n        [view setFrameSize: kept.sizeValue];', '    [view setFrameSize: kept.sizeValue];'),
}
NIB_MUTATIONS = {
    # The Japanese single window said only part of the word.
    'ja-label': ('ja', 'id="qre-RZ-uY4">', 'title="倍率"', 'title="率"'),
    # The Korean slash of the single window was narrower than its text.
    'ko-slash': ('ko', 'id="200">', '<rect key="frame" x="54" y="6" width="19" height="14"/>', '<rect key="frame" x="56" y="6" width="14" height="14"/>'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS) + sorted(NIB_MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
toolbar = (root/'Sources/Windows/TSToolbarController.m').read_text()

fragments = []
def method(signature):
    fragment = production_method(toolbar, signature)
    fragments.append(('complete method:'+signature, toolbar, fragment))
    return fragment
def span(first, last):
    start = toolbar.index(first); end = toolbar.index(last, start) + len(last)
    fragment = toolbar[start:end]
    assert toolbar.count(fragment) == 1
    fragments.append(('statements:'+first, toolbar, fragment))
    return fragment

helper = span('static const void *TSToolbarViewSizeKey', '        [view setFrameSize: kept.sizeValue];\n}')
scale = span('static const CGFloat TSScaleItemSpaceAfterArrows', ';')
methods = '\n'.join(method(s) for s in [
    'static NSMenu *TSPreviewMagnificationMenu(NSMenu *menu)',
    '- (void)prepareScaleToolbarView:(NSView *)scaleView',
    '- (NSMenu *)magnificationMenuForScaleLabel',
    '- (void)showMagnificationMenuFromScaleLabel:(NSClickGestureRecognizer *)recognizer',
    '- (NSToolbarItem*) makeToolbarItemWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey customView:(id)customView',
    '- (NSToolbarItem*) makeToolbarItemFixedWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey customView:(id)customView'])

# The item of every nib view in the toolbars goes through the fixed helper, and the Scale items
# prepare their view first.
item_for = production_method(toolbar, '- (NSToolbarItem *) toolbar: (NSToolbar *)toolbar itemForItemIdentifier:')
OUTLETS = ['gotopageOutlet', 'gotopageOutletKK', 'sgotopageOutletKK', 'magnificationOutlet', 'magnificationOutletKK', 'smagnificationOutletKK']
for outlet in OUTLETS:
    assert item_for.count('customView:%s]' % outlet) == 1, outlet
    call = item_for.index('customView:%s]' % outlet)
    assert item_for.rindex('makeToolbarItemFixedWithItemIdentifier:', 0, call) > item_for.rindex('if ([itemIdent isEqual:', 0, call), 'Fixed helper: '+outlet

if args.mutation in MUTATIONS:
    old, new = MUTATIONS[args.mutation]
    assert (helper + methods).count(old) == 1, args.mutation
    helper, methods = helper.replace(old, new), methods.replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
static BOOL atLeastMonterey = YES;
static NSString *kTypesetTID = @"Typeset", *skTypesetTID = @"TypesetSplit";
HELPER
SCALE
@interface TSDocument : NSObject
@property (strong) id gotopageOutlet, gotopageOutletKK, sgotopageOutletKK, magnificationOutlet, magnificationOutletKK, smagnificationOutletKK;
@end
@implementation TSDocument
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {}
- (NSToolbarItem *)makeToolbarItemWithItemIdentifier:(NSString *)itemIdent key:(NSString *)itemKey
{ NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdent]; item.label = itemKey; return item; }
METHODS
@end
static int failures;
static void Check(BOOL ok, NSString *message) { if (!ok) { NSLog(@"FAIL: %@", message); failures++; } }
static NSArray<NSTextField *> *Labels(NSView *content) {
 NSMutableArray *labels = [NSMutableArray array];
 for (NSView *v in content.subviews) if ([v isKindOfClass:NSTextField.class] && ![(NSTextField *)v isEditable] && ![(NSTextField *)v action]) [labels addObject:v];
 return labels;
}
static NSArray<NSString *> *Words(NSView *content) {
 NSMutableArray *words = [NSMutableArray array];
 for (NSTextField *label in Labels(content)) {
  NSString *word = [label.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (word.length && ![word isEqual:@"1"]) [words addObject:word];
 }
 return [words sortedArrayUsingSelector:@selector(compare:)];
}
int main(int argc, char **argv) { @autoreleasepool {
 TSInstallAppKitIsolation(); [NSApplication sharedApplication];
 NSString *language = @(argv[1]);
 NSString *loaded = NSBundle.mainBundle.preferredLocalizations.firstObject;
 Check([loaded isEqual:[language isEqual:@"Base"] ? @"en" : language], [NSString stringWithFormat:@"Requested localization %@, got %@", language, loaded]);
 TSDocument *d = [TSDocument new];
 NSArray *objects = nil;
 Check([[[NSNib alloc] initWithNibNamed:@"TSDocument" bundle:nil] instantiateWithOwner:d topLevelObjects:&objects], @"TSDocument loads");
 NSMutableDictionary *words = [NSMutableDictionary dictionary];
 for (NSString *outlet in @[@"gotopageOutlet", @"gotopageOutletKK", @"sgotopageOutletKK", @"magnificationOutlet", @"magnificationOutletKK", @"smagnificationOutletKK"]) {
  NSBox *box = [d valueForKey:outlet];
  NSString *where = [NSString stringWithFormat:@"%@ %@", language, outlet];
  Check([box isKindOfClass:NSBox.class], [@"View in the nib: " stringByAppendingString:where]);
  if (![box isKindOfClass:NSBox.class]) continue;
  NSView *content = box.contentView;
  BOOL scale = [outlet containsString:@"magnification"];
  NSUInteger fields = 0, steppers = 0;
  for (NSView *v in content.subviews) {
   if ([v isKindOfClass:NSTextField.class] && [(NSTextField *)v isEditable]) fields++;
   if ([v isKindOfClass:NSStepper.class]) steppers++;
   // Labels may run over the edge of the view, as they always have; the controls stay inside it.
   BOOL label = [v isKindOfClass:NSTextField.class] && ![(NSTextField *)v isEditable];
   NSRect shown = label ? NSIntersectionRect(v.frame, content.bounds) : v.frame;
   Check(!v.isHidden && NSWidth(v.frame) > 4 && NSHeight(v.frame) > 4 && NSWidth(shown) > 4 && NSContainsRect(NSInsetRect(content.bounds, -2, -2), shown),
         [NSString stringWithFormat:@"%@: %@ %@ shown inside the view", where, NSStringFromClass(v.class), NSStringFromRect(shown)]);
  }
  Check(fields == 1 && steppers == (scale ? 1 : 0), [NSString stringWithFormat:@"%@: %lu fields, %lu arrows", where, (unsigned long)fields, (unsigned long)steppers]);
  for (NSTextField *label in Labels(content)) {
   NSSize need = label.cell.cellSize;
   Check(need.width <= NSWidth(label.frame) + 0.5, [NSString stringWithFormat:@"%@: label '%@' needs %.1f points, has %.1f", where, label.stringValue, need.width, NSWidth(label.frame)]);
  }
  words[outlet] = Words(content);
  Check([words[outlet] count] >= 1, [@"Words in the view: " stringByAppendingString:where]);

  // The item gets its view at its size, also after the sheet has taken it.
  NSRect first = box.frame;
  if (scale) [d prepareScaleToolbarView:box];
  NSToolbarItem *item = [d makeToolbarItemFixedWithItemIdentifier:outlet key:outlet customView:box];
  NSSize size = box.frame.size;
  Check(item.view == box && size.width > 0 && size.height == NSHeight(first), [@"First item: " stringByAppendingString:where]);
  // The box has no size of its own: it keeps its size through constraints of its own, whatever size
  // the toolbar or the sheet gives it.
  NSUInteger own = 0;
  for (NSLayoutConstraint *c in box.constraints)
   if (c.isActive && c.priority == NSLayoutPriorityRequired && c.firstItem == box && !c.secondItem && c.relation == NSLayoutRelationEqual &&
       ((c.firstAttribute == NSLayoutAttributeWidth && c.constant == size.width) || (c.firstAttribute == NSLayoutAttributeHeight && c.constant == size.height))) own++;
  Check(own == 2, [NSString stringWithFormat:@"%@: %lu constraints of its own keep the size %@", where, (unsigned long)own, NSStringFromSize(size)]);
  [d makeToolbarItemFixedWithItemIdentifier:outlet key:outlet customView:box];
  NSUInteger again = 0;
  for (NSLayoutConstraint *c in box.constraints) if (!c.secondItem && c.firstItem == box) again++;
  Check(again == 2, [NSString stringWithFormat:@"%@: the constraints are made once (%lu)", where, (unsigned long)again]);
  [box setFrame:NSZeroRect];
  if (scale) [d prepareScaleToolbarView:box];
  item = [d makeToolbarItemFixedWithItemIdentifier:outlet key:outlet customView:box];
  Check(item.view == box && NSEqualSizes(box.frame.size, size), [NSString stringWithFormat:@"%@: item after the sheet gets the view at %@, not %@", where, NSStringFromSize(size), NSStringFromSize(box.frame.size)]);
  [box setFrameSize:NSMakeSize(size.width, 0)];
  item = [d makeToolbarItemFixedWithItemIdentifier:outlet key:outlet customView:box];
  Check(NSEqualSizes(box.frame.size, size), [@"No height alone: " stringByAppendingString:where]);
  // A size the view has on its own is kept.
  [box setFrameSize:NSMakeSize(size.width + 7, size.height)];
  item = [d makeToolbarItemFixedWithItemIdentifier:outlet key:outlet customView:box];
  Check(NSWidth(box.frame) == size.width + 7, [@"A size of its own is kept: " stringByAppendingString:where]);
 }
 // The single window shows the words of the Preview window.
 Check([words[@"sgotopageOutletKK"] isEqual:words[@"gotopageOutletKK"]], [NSString stringWithFormat:@"%@ Go to Page: single window %@, Preview window %@", language, words[@"sgotopageOutletKK"], words[@"gotopageOutletKK"]]);
 Check([words[@"smagnificationOutletKK"] isEqual:words[@"magnificationOutletKK"]], [NSString stringWithFormat:@"%@ Scale: single window %@, Preview window %@", language, words[@"smagnificationOutletKK"], words[@"magnificationOutletKK"]]);

 // The other helper (buttons and fields) does the same.
 NSButton *button = [NSButton buttonWithTitle:@"Typeset" target:nil action:nil];
 [button setFrameSize:NSMakeSize(80, 24)];
 [d makeToolbarItemWithItemIdentifier:@"Typeset" key:@"Typeset" customView:button];
 Check(button.constraints.count == 0, @"A button keeps its own size: no constraints of its own");
 [button setFrame:NSZeroRect];
 [d makeToolbarItemWithItemIdentifier:@"Typeset" key:@"Typeset" customView:button];
 Check(NSEqualSizes(button.frame.size, NSMakeSize(80, 24)), [NSString stringWithFormat:@"Button after the sheet: %@", NSStringFromSize(button.frame.size)]);
 // A view first met with no size is not remembered: a later size of its own is kept.
 NSView *late = [[NSView alloc] initWithFrame:NSZeroRect];
 [d makeToolbarItemFixedWithItemIdentifier:@"Late" key:@"Late" customView:late];
 [late setFrameSize:NSMakeSize(50, 20)];
 [d makeToolbarItemFixedWithItemIdentifier:@"Late" key:@"Late" customView:late];
 [late setFrame:NSZeroRect];
 [d makeToolbarItemFixedWithItemIdentifier:@"Late" key:@"Late" customView:late];
 Check(NSEqualSizes(late.frame.size, NSMakeSize(50, 20)), [NSString stringWithFormat:@"View first met with no size: %@", NSStringFromSize(late.frame.size)]);
 if (failures) exit(1);
 NSLog(@"%@ PASS: the toolbar views of the document nib keep their fields, arrows and words, and their size after the sheet", language);
}}
'''
languages = sorted(p.parent.stem for p in (root/'Resources/Interfaces').glob('*.lproj/TSDocument.nib'))
assert len(languages) == 12 and 'Base' in languages, languages
program = program.replace('HELPER', helper).replace('SCALE', scale).replace('METHODS', methods)
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='TeXShop-toolbar-item-views-') as tmp:
    tmp = Path(tmp)
    app = tmp/'ToolbarItemViewsTest.app'; mac = app/'Contents/MacOS'; mac.mkdir(parents=True)
    (app/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'org.texshop.ToolbarItemViewsTest.'+tmp.name,
        'CFBundleExecutable': 'ToolbarItemViewsTest', 'CFBundlePackageType': 'APPL', 'LSUIElement': True, 'CFBundleDevelopmentRegion': 'en'}))
    for language in languages:
        res = app/f'Contents/Resources/{language}.lproj'; res.mkdir(parents=True)
        nib = root/f'Resources/Interfaces/{language}.lproj/TSDocument.nib'
        (res/'TSDocument.nib').mkdir()
        shutil.copy(nib/'keyedobjects.nib', res/'TSDocument.nib')
    if args.mutation in NIB_MUTATIONS:
        language, anchor, old, new = NIB_MUTATIONS[args.mutation]
        source = (root/f'Resources/Interfaces/{language}.lproj/TSDocument.nib/designable.nib').read_text()
        at = source.index(anchor); end = source.index(old, at)
        assert end - at < 2000, args.mutation
        source = source[:end] + new + source[end+len(old):]
        (tmp/'in.xib').write_text(source)
        subprocess.run(['xcrun', 'ibtool', '--compile', str(tmp/'out.nib'), str(tmp/'in.xib')], check=True, capture_output=True)
        shutil.copy(tmp/'out.nib', app/f'Contents/Resources/{language}.lproj/TSDocument.nib/keyedobjects.nib')
    source = tmp/'Test.m'; source.write_text(program)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-w', *include_args(root), '-I'+str(root/'Tests'),
                    '-framework', 'Cocoa', str(source), '-o', str(mac/'ToolbarItemViewsTest')], check=True)
    home = tmp/'Home'; (home/'Library/Preferences').mkdir(parents=True)
    failed = 0
    try:
        for language in languages:
            locale = 'en' if language == 'Base' else language
            result = subprocess.run([str(mac/'ToolbarItemViewsTest'), language, '-AppleLanguages', f'({locale})'],
                                    env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp)}, capture_output=True, text=True)
            sys.stderr.write('\n'.join(line for line in result.stderr.splitlines() if 'PASS' in line or 'FAIL' in line) + '\n')
            failed += result.returncode != 0
    finally:
        subprocess.run(['/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister', '-u', str(app)],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if failed:
        sys.exit(f'FAIL: {failed} languages')
    print('PASS: toolbar views of the document nib in 12 languages')
