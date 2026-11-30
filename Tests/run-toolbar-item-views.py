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
- every label fits its text, and the single window and the image window (an image opened by itself)
  show the same words as the Preview window (the Japanese single window and image window once said
  only "率" for "倍率");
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
    # The Japanese image window said only part of the word too.
    'ja-image-label': ('ja', 'id="366">', 'title="倍率"', 'title="率"'),
    # The arrows of the image window's Scale item did nothing.
    'image-stepper-unwired': ('ja', 'id="364">', '<action selector="doStepper:" target="314"', '<!--x-->'),
    # The Dutch image window placed the parts of Go to Page otherwise than the Preview window.
    'nl-image-layout': ('nl', 'id="370">', '<rect key="frame" x="93" y="-19" width="27" height="42"/>', '<rect key="frame" x="91" y="-20" width="31" height="42"/>'),
    'ko-slash': ('ko', 'id="200">', '<rect key="frame" x="54" y="6" width="19" height="14"/>', '<rect key="frame" x="56" y="6" width="14" height="14"/>'),
}
parser = argparse.ArgumentParser(description=__doc__)
STATIC_MUTATIONS = {
    # The image window's page buttons drew other arrows than the Preview window's.
    'image-arrow-symbol': 'arrow-up',
    # The image window's Mouse Mode item went back to the old matrix of square buttons.
    'image-mouse-matrix': 'mouse',
    # A Portuguese name of the image window differed from the Preview window's.
    'pt-image-name': 'pt',
    # The image window's tool tips of the page buttons differed in Japanese.
    'ja-image-tooltip': 'ja',
    # The tools of the image window's Mouse Mode item took the tags in another order than its symbols.
    'image-mouse-tags-swapped': 'tags',
    # The item sent its tool to the document's matrix (in a localized nib, the Preview window's).
    'image-mouse-document-matrix': 'target',
    # The arrows of the image window stopped at 1000 while the field takes up to PDF_MAX_SCALE.
    'image-stepper-max': 'max',
    # The Mouse Mode menu of the image window kept the check that the nib had.
    'image-menu-two-checks': 'menu',
    # The image was not inverted when the Appearance of the Preview is Dark.
    'image-not-inverted': 'appearance',
    # The image followed only Settings, not the document's own Appearance (#84).
    'image-settings-only': 'appearance',
    # A document's own Appearance did not reach the image window.
    'image-own-not-told': 'appearance',
    # The image window offered no Appearance item.
    'image-no-appearance-item': 'appearance',
    # The image view took the light appearance while inverted: the scroll bars took it, and it no longer heard macOS go back to light.
    'image-pins-aqua': 'appearance',
    # The space around a small picture stayed light when the picture was shown dark.
    'image-margin-not-filled': 'appearance',
}
parser.add_argument('--mutation', choices=sorted(MUTATIONS) + sorted(NIB_MUTATIONS) + sorted(STATIC_MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
toolbar = (root/'Sources/Windows/TSToolbarController.m').read_text()

# The image window (an image opened by itself, PDFView toolbar) and the Preview window (PDFKit
# toolbar) have the same items for the same commands: the same names in every language, the same
# symbols, and the same tools in the Mouse Mode item.
import json
def strings(language):
    data = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(root/f'Resources/Interfaces/{language}.lproj/ToolbarItems.strings')],
                          check=True, capture_output=True).stdout
    return json.loads(data)
SAME = [('PreviousPageButton', 'PreviousPageButtonKIT', 'all'), ('NextPageButton', 'NextPageButtonKIT', 'all'),
        # The second pair of page buttons of the image window says "Alternate" in the sheet.
        ('PreviousPage', 'PreviousPageButtonKIT', 'label tooltip'), ('NextPage', 'NextPageButtonKIT', 'label tooltip'),
        ('GotoPage', 'GotoPageKIT', 'all'), ('Magnification', 'MagnificationKIT', 'all'),
        ('GotoPageSplit', 'GotoPageKIT', 'all'), ('MagnificationSplit', 'MagnificationKIT', 'all'), ('MouseMode', 'MouseModeKIT', 'label palette')]
problems = []
for path in sorted((root/'Resources/Interfaces').glob('*.lproj/ToolbarItems.strings')):
    language = path.parent.stem
    table = strings(language)
    if args.mutation == 'pt-image-name' and language == 'pt':
        table['tiLabelGotoPage'] = 'Ir para pág.'
    if args.mutation == 'ja-image-tooltip' and language == 'ja':
        table['tiToolTipPreviousPage'] = '前のページへ移動します'
    for old, new, kinds in SAME:
        for kind, prefix in (('label', 'tiLabel'), ('palette', 'tiPaletteLabel'), ('tooltip', 'tiToolTip')):
            if kinds != 'all' and kind not in kinds.split():
                continue
            if table.get(prefix + old) != table.get(prefix + new):
                problems.append(f'{language}: {prefix}{old} {table.get(prefix + old)!r}, {prefix}{new} {table.get(prefix + new)!r}')
def branch(ident):
    item_for = production_method(toolbar, '- (NSToolbarItem *) toolbar: (NSToolbar *)toolbar itemForItemIdentifier:')
    start = item_for.index('if ([itemIdent isEqual: %s])' % ident)
    return item_for[start:item_for.index('\n\n', start)]
code = toolbar
if args.mutation == 'image-arrow-symbol':
    code = code.replace('symbolName: @"arrow.up.doc" accessibility: @"Previous Page" imageName:@"PreviousPageAlternateAction" newImageName:@"PreviousPageAlternateAction" target:self action:@selector(doPreviousPage:)]',
                        'symbolName: @"arrow.up" accessibility: @"Previous Page" imageName:@"PreviousPageAction" newImageName:@"arrow.up" target:self action:@selector(doPreviousPage:)]', 1)
if args.mutation == 'image-mouse-tags-swapped':
    code = code.replace('@[@(MOUSE_MODE_SCROLL), @(MOUSE_MODE_MAG_GLASS), @(MOUSE_MODE_MAG_GLASS_L), @(MOUSE_MODE_SELECT)]',
                        '@[@(MOUSE_MODE_SELECT), @(MOUSE_MODE_MAG_GLASS_L), @(MOUSE_MODE_MAG_GLASS), @(MOUSE_MODE_SCROLL)]', 1)
if args.mutation == 'image-mouse-document-matrix':
    code = code.replace('target: imageView action: @selector(changeMouseMode:)]', 'target: mouseModeMatrix.target action: mouseModeMatrix.action]', 1)
if args.mutation == 'image-mouse-matrix':
    code = code.replace('toolbarItem = [self makeImageMouseModeItemWithItemIdentifier:itemIdent];', 'toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:mouseModeMatrix];', 1)
toolbar_for_checks = code
def symbols_of(text):
    return re.findall(r'symbolName: @"([^"]+)"', text)
# The image window's page buttons are made where the Preview window's are (makePreviewPageItemWithItemIdentifier:),
# with the same arrows; its second pair (PreviousPage, NextPage) is read as the first (#27).
for ident, kit in (('kPreviousPageButtonTID', 'kPreviousPageButtonKKTID'), ('kNextPageButtonTID', 'kNextPageButtonKKTID')):
    mine = re.search(r'if \(\[itemKey isEqual: %s\]\)\s*return \[self makeToolbarSymbolsItemWithItemIdentifier:[^;]*;' % ident, code)
    theirs = re.search(r'if \(\[itemKey isEqual: %s\]\)\s*return \[self makeToolbarSymbolsItemWithItemIdentifier:[^;]*;' % kit, code)
    if not mine or not theirs or symbols_of(mine.group(0)) != symbols_of(theirs.group(0)) or re.findall(r'imageName:@"[^"]+"', mine.group(0)) != re.findall(r'imageName:@"[^"]+"', theirs.group(0)):
        problems.append(f'{ident}: the image window draws other page arrows than {kit}')
mouse = re.search(r'if \(\[itemIdent isEqual: kMouseModeTID\]\) \{\s*toolbarItem = \[self (\w+)', code)
if not mouse or mouse.group(1) != 'makeImageMouseModeItemWithItemIdentifier':
    problems.append('kMouseModeTID: the image window does not build the Mouse Mode item like the Preview window')
image_mouse = production_method(code, '- (NSToolbarItem *)makeImageMouseModeItemWithItemIdentifier:(NSString *)itemIdent')
kit_mouse = production_method(code, '- (NSToolbarItem*) makeMouseModeItemWithItemIdentifier:')
kit_symbols = re.findall(r'imageWithSystemSymbolName: @"([^"]+)"', kit_mouse)
kit_tips = re.findall(r'@"(tiToolTipMouseMode\w+)"', kit_mouse)
image_symbols = re.findall(r'@"([a-z.]+)"', image_mouse[image_mouse.index('NSArray *symbols'):image_mouse.index(';', image_mouse.index('NSArray *symbols'))])
image_tips = re.findall(r'@"(tiToolTipMouseMode\w+)"', image_mouse)
# The image view has no text: its four tools are Scroll, the two magnifying glasses and Select.
tools = {'hand.point.up.left': 'tiToolTipMouseModeScroll', 'text.magnifyingglass': 'tiToolTipMouseModeMagnify',
         'magnifyingglass': 'tiToolTipMouseModeMagnifyLarge', 'rectangle.dashed': 'tiToolTipMouseModeSelectPDF'}
if image_symbols != list(tools) or image_tips != list(tools.values()) or \
   any(kit_tips[kit_symbols.index(symbol)] != tip for symbol, tip in tools.items()):
    problems.append(f'Mouse Mode of the image window: {image_symbols} {image_tips}, Preview window {kit_symbols} {kit_tips}')
# Each symbol carries the tag of its tool, in the same order.
tags_line = re.search(r'NSArray \*segmentTags = @\[([^;]*)\];', image_mouse)
tags = re.findall(r'MOUSE_MODE_\w+', tags_line.group(1)) if tags_line else []
if tags != ['MOUSE_MODE_SCROLL', 'MOUSE_MODE_MAG_GLASS', 'MOUSE_MODE_MAG_GLASS_L', 'MOUSE_MODE_SELECT']:
    problems.append('Mouse Mode of the image window: tags %s for the symbols %s' % (tags, image_symbols))
# It goes to the image view itself and shows its tool: in a localized nib the document's own
# mouseModeMatrix is the five-tool matrix of the Preview window.
if 'MyPDFView *imageView = pdfView;' not in image_mouse or 'target: imageView action: @selector(changeMouseMode:)' not in image_mouse \
   or 'selectSegmentWithTag: [imageView mouseMode]' not in image_mouse or 'mouseModeMatrix.target' in image_mouse:
    problems.append('Mouse Mode of the image window does not go to the image view')
pdfview = (root/'Sources/Preview/MyPDFView.m').read_text()
if args.mutation == 'image-stepper-max':
    pdfview = pdfview.replace('\t[myStepper setMaxValue: PDF_MAX_SCALE];\n', '', 1)
if args.mutation == 'image-not-inverted':
    pdfview = pdfview.replace('self.contentFilters = invert ? TSPreviewInversionFilters() : @[];', 'self.contentFilters = @[];', 1)
if args.mutation == 'image-settings-only':
    pdfview = pdfview.replace('return self.myDocument ? [self.myDocument previewAppearanceMode] : [SUD integerForKey: TSPreviewAppearanceModeKey];', 'return [SUD integerForKey: TSPreviewAppearanceModeKey];', 1)
if args.mutation == 'image-pins-aqua':
    pdfview = pdfview.replace('	self.contentFilters = invert ? TSPreviewInversionFilters() : @[];', '	self.appearance = invert ? [NSAppearance appearanceNamed: NSAppearanceNameAqua] : nil;\n	self.contentFilters = invert ? TSPreviewInversionFilters() : @[];', 1)
if args.mutation == 'image-margin-not-filled':
    pdfview = pdfview.replace('		if (imageInverted && [NSGraphicsContext currentContextDrawingToScreen])', '		if (NO && imageInverted && [NSGraphicsContext currentContextDrawingToScreen])', 1)
if args.mutation == 'image-menu-two-checks':
    pdfview = pdfview.replace('[item setState: ([item tag] == mouseMode) ? NSControlStateValueOn : NSControlStateValueOff];', 'if ([item tag] == mouseMode) [item setState: NSControlStateValueOn];', 1)
awake = production_method(pdfview, '- (void)awakeFromNib')
if '[myStepper setMaxValue: PDF_MAX_SCALE];' not in awake or '[myStepper1 setMaxValue: PDF_MAX_SCALE];' not in awake or '[self showMouseModeInMenu];' not in awake:
    problems.append('MyPDFView awakeFromNib: the arrows stop before PDF_MAX_SCALE or the menu keeps the check of the nib')
# The image follows the Appearance of the Preview: Settings, or the document's own (#84). Dark inverts it
# with the filters of the Preview window's pages; System follows macOS.
mode_method = production_method(pdfview, '- (NSInteger)imageAppearanceMode')
update = production_method(pdfview, '- (void)updateImageAppearance')
if 'return self.myDocument ? [self.myDocument previewAppearanceMode] : [SUD integerForKey: TSPreviewAppearanceModeKey];' not in mode_method \
   or 'TSPreviewShouldInvert([self imageAppearanceMode], NSApp.effectiveAppearance)' not in update \
   or 'self.contentFilters = invert ? TSPreviewInversionFilters() : @[];' not in update or 'self.wantsLayer = YES;' not in update \
   or 'selector: @selector(imageAppearanceDefaultsChanged:)' not in awake or '[self updateImageAppearance];' not in awake \
   or '[self updateImageAppearance];' not in production_method(pdfview, '- (void)viewDidChangeEffectiveAppearance') \
   or 'self.appearance' in update or 'TSPreviewMatchScrollerKnob(self.enclosingScrollView, invert);' not in update:
    problems.append('MyPDFView does not show the image in the Appearance of the Preview')
draw = production_method(pdfview, '- (void)drawRect:(NSRect)aRect')
image_branch = draw[draw.index('else if ((documentType == isTIFF) || (documentType == isJPG) || (documentType == isEPS))'):]
fill = '		if (imageInverted && [NSGraphicsContext currentContextDrawingToScreen])\n		{\n			[[NSColor whiteColor] set];\n			NSRectFill(aRect);\n		}'
if fill not in image_branch or image_branch.index(fill) > image_branch.index('NSRectClip(pageRect);'):
    problems.append('MyPDFView: the space around a picture shown dark is not inverted with it')
theme = (root/'Sources/Editor/TSDocument-WindowTheme.m').read_text()
if args.mutation == 'image-own-not-told':
    theme = theme.replace('    [(MyPDFView *)[self pdfView] updateImageAppearance];\n', '', 1)
if '[(MyPDFView *)[self pdfView] updateImageAppearance];' not in production_method(theme, '- (void) updatePreviewAppearance'):
    problems.append('A document with its own Appearance does not tell the image window')
image_lists = code[code.index('static NSArray *TSImageToolbarAllowedItems(void)'):code.index('- (void) setupToolbar\n')]
if args.mutation == 'image-no-appearance-item':
    image_lists = image_lists.replace('kMouseModeTID,\n             TSPreviewAppearanceToolbarID, NSToolbarPrintItemIdentifier', 'kMouseModeTID,\n             NSToolbarPrintItemIdentifier', 1)
if image_lists.count('TSPreviewAppearanceToolbarID') != 2:
    problems.append('The image window does not offer the Appearance item in its list and its default set')
setup = production_method(code, '- (void) setupToolbar')
if 'kPDFKitToolbarIdentifier, kFullWindowToolbarIdentifier, kPDFToolbarIdentifier]' not in setup:
    problems.append('A toolbar of the image window saved before 6.00 does not get the Appearance item once')
menu = production_method(pdfview, '- (void)showMouseModeInMenu')
if 'for (NSMenuItem *item in [mouseModeMenu itemArray])' not in menu or '? NSControlStateValueOn : NSControlStateValueOff' not in menu:
    problems.append('MyPDFView showMouseModeInMenu: other tools keep their checks')
change = production_method(pdfview, '- (void)changeMouseMode: (id)sender')
if 'NSSegmentedControl' not in change or 'tagForSegment:' not in change or 'selectSegmentWithTag: mouseMode' not in change or '[self showMouseModeInMenu];' not in change:
    problems.append('MyPDFView changeMouseMode: does not follow the Mouse Mode item of the toolbar')
if problems:
    sys.exit('FAIL: the image window and the Preview window differ:\n  ' + '\n  '.join(problems))
print('PASS: the image window has the names, arrows and Mouse Mode tools of the Preview window in %d languages' % len(list((root/'Resources/Interfaces').glob('*.lproj/ToolbarItems.strings'))))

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
// The views and windows of the nib that take these commands (MyPDFView and the others are not built here).
@interface NSObject (ScaleCommands)
@end
@implementation NSObject (ScaleCommands)
- (void)doStepper:(id)sender {}
- (void)changeScale:(id)sender {}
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
  // The arrows change the scale of the view whose field they sit next to.
  if (scale) {
   NSStepper *arrows = nil; NSTextField *field = nil;
   for (NSView *v in content.subviews) {
    if ([v isKindOfClass:NSStepper.class]) arrows = (NSStepper *)v;
    if ([v isKindOfClass:NSTextField.class] && [(NSTextField *)v isEditable]) field = (NSTextField *)v;
   }
   Check(arrows.action == NSSelectorFromString(@"doStepper:") && arrows.target && arrows.target == field.target && field.action == NSSelectorFromString(@"changeScale:"),
         [NSString stringWithFormat:@"%@: the arrows send %@ to %@, the field %@ to %@", where, NSStringFromSelector(arrows.action), arrows.target, NSStringFromSelector(field.action), field.target]);
  }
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
 // The image window (an image opened by itself) has the views of the Preview window: the same parts,
 // at the same places, in a view of the same size.
 for (NSArray *pair in @[@[@"gotopageOutlet", @"gotopageOutletKK"], @[@"magnificationOutlet", @"magnificationOutletKK"]]) {
  NSBox *image = [d valueForKey:pair[0]], *preview = [d valueForKey:pair[1]];
  NSMutableDictionary *(^parts)(NSBox *) = ^NSMutableDictionary *(NSBox *box) {
   NSMutableDictionary *found = [NSMutableDictionary dictionary];
   for (NSView *v in box.contentView.subviews) {
    NSString *key = [v isKindOfClass:NSStepper.class] ? @"arrows" : [(NSTextField *)v isEditable] ? @"field"
                  : [@"label " stringByAppendingString:[[(NSTextField *)v stringValue] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    found[key] = NSStringFromRect(v.frame);
   }
   return found;
  };
  Check([parts(image) isEqual:parts(preview)] && NSEqualSizes(image.frame.size, preview.frame.size),
        [NSString stringWithFormat:@"%@ %@ %@ %@ and %@ %@ %@", language, pair[0], NSStringFromSize(image.frame.size), parts(image), pair[1], NSStringFromSize(preview.frame.size), parts(preview)]);
 }
 // The image window (an image opened by itself) shows them too.
 Check([words[@"gotopageOutlet"] isEqual:words[@"gotopageOutletKK"]], [NSString stringWithFormat:@"%@ Go to Page: image window %@, Preview window %@", language, words[@"gotopageOutlet"], words[@"gotopageOutletKK"]]);
 Check([words[@"magnificationOutlet"] isEqual:words[@"magnificationOutletKK"]], [NSString stringWithFormat:@"%@ Scale: image window %@, Preview window %@", language, words[@"magnificationOutlet"], words[@"magnificationOutletKK"]]);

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
