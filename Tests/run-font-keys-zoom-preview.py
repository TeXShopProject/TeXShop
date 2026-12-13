#!/usr/bin/env python3
"""Bigger and Smaller in the Font menu zoom a PDF that has the keyboard, in the Preview and in the
Experiment output, and still change the font of a text box selected while annotations are edited.
The real font manager sends -changeFont: to a probe view running the code of
TSFontKeyZoom.h, -[MyPDFKitView changeFont:] and -[ScrapPDFKitView changeFont:]; every menu
still sends Bigger and Smaller to the font manager with the tags it reads."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re, subprocess, os, sys
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check

root = Path(__file__).resolve().parent.parent
helper_path = root/'Sources/Preview/TSFontKeyZoom.h'
preview_path = root/'Sources/Preview/MyPDFKitView-Annotations.m'
scrap_path = root/'Sources/Preview/ScrapPDFKitView.m'
panel_path = root/'Sources/Preview/TSExperimentPanelResponder.h'


def body(src, signature):
    start = src.index(signature)
    open_brace = src.index('{', start)
    depth = 0
    for i in range(open_brace, len(src)):
        depth += {'{': 1, '}': -1}.get(src[i], 0)
        if depth == 0:
            return src[open_brace + 1:i]
    broken(f'no end of {signature}')


def preview_part(src):
    """The start of -[MyPDFKitView changeFont:], up to where it changes a text box."""
    code = body(src, '- (void) changeFont: (id) sender')
    end = code.index('// Skip out if')
    return code[:end]


def scrap_parts(src):
    """The responder after the output panel, and the methods of ScrapPDFKitView that put it there
    and that zoom the output."""
    a = src.index('@interface TSExperimentOutputResponder')
    b = src.index('@end', src.index('@implementation TSExperimentOutputResponder')) + 4
    view_change = src.index('- (void)changeFont:(nullable NSFontManager *)sender', b)
    methods = ''
    for signature in ('- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow', '- (void)followOutputResponder'):
        methods += signature + ' {' + body(src, signature) + '}\n'
    methods += '- (void)changeFont:(nullable NSFontManager *)sender {' + body(src[view_change:], '- (void)changeFont:') + '}\n'
    return src[a:b].replace('ScrapPDFKitView', 'ScrapProbe'), methods


def probe(helper, preview, scrap, panel):
    responder, scrap_methods = scrap_parts(scrap)
    program = helper.replace('#pragma once', '') + panel.replace('#pragma once', '') + r'''
// Preview › Drawer (#102): stands in for TSDrawerSide.h; run-drawer-menu-check.py tests it.
@protocol TSDrawerToggling
- (void)toggleDrawer:(nullable id)sender;
@end
static void TSCheckDrawerItem(NSMenuItem *item, id drawer) { item.state = NSControlStateValueOff; }
@interface ProbeView : PDFView {
@public
    BOOL _editMode;
    PDFAnnotation *_activeAnnotation;
}
@property NSInteger zoomedIn, zoomedOut;
@property BOOL changedFont;
@end
@implementation ProbeView
- (void)zoomIn:(id)sender { self.zoomedIn++; }
- (void)zoomOut:(id)sender { self.zoomedOut++; }
- (void)changeFont:(id)sender {
''' + preview_part(preview) + r'''
    self.changedFont = YES;
}
@end
@interface ScrapProbe : PDFView <NSFontChanging>
@property NSInteger zoomedIn, zoomedOut;
- (void)zoomToContentWidthOnly:(BOOL)widthOnly;
@end
''' + responder + r'''
@interface ScrapProbe ()
@property (nonatomic, strong, nullable) TSExperimentOutputResponder *outputResponder;
@end
@implementation ScrapProbe
- (void)zoomIn:(id)sender { self.zoomedIn++; }
- (void)zoomOut:(id)sender { self.zoomedOut++; }
- (void)zoomToContentWidthOnly:(BOOL)widthOnly { }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; [self followOutputResponder]; }
''' + scrap_methods + r'''
@end
// The document behind the panel: what came after the panel before.
@interface Behind : NSResponder
@property NSInteger changes;
@end
@implementation Behind
- (void)changeFont:(id)sender { self.changes++; }
@end
// Sends the font manager's message along the responder chain from where the keyboard is.
@interface Chain : NSObject
@property (nonatomic, weak) NSResponder *start;
@end
@implementation Chain
- (void)changeFont:(id)sender { [self.start tryToPerform:_cmd with:sender]; }
@end

static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

static NSMenuItem *SizeItem(NSInteger tag) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(modifyFont:) keyEquivalent:@""];
    item.tag = tag;
    return item;
}

int main(void) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    [NSApplication sharedApplication];
    NSFontManager *fonts = [NSFontManager sharedFontManager];
    NSMenuItem *bigger = SizeItem(NSSizeUpFontAction), *smaller = SizeItem(NSSizeDownFontAction);
    NSMenuItem *bold = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(addFontTrait:) keyEquivalent:@""];
    bold.tag = NSBoldFontMask;
    PDFAnnotation *textBox = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(0, 0, 50, 20) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
    PDFAnnotation *square = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(0, 0, 50, 20) forType:PDFAnnotationSubtypeSquare withProperties:nil];

    // Preview: {edit mode, selected annotation, menu item, zoom in, zoom out, reaches the font change}
    struct { BOOL edit; PDFAnnotation *annotation; NSMenuItem *item; NSInteger in, out; BOOL font; const char *name; } cases[] = {
        {NO, nil, bigger, 1, 0, NO, "Bigger while reading"},
        {NO, nil, smaller, 0, 1, NO, "Smaller while reading"},
        {NO, textBox, bigger, 1, 0, NO, "Bigger with a text box selected but no annotation editing"},
        {YES, nil, bigger, 1, 0, NO, "Bigger while editing annotations with none selected"},
        {YES, square, smaller, 0, 1, NO, "Smaller while editing annotations with a square selected"},
        {YES, textBox, bigger, 0, 0, YES, "Bigger with a text box selected while editing annotations"},
        {YES, textBox, smaller, 0, 0, YES, "Smaller with a text box selected while editing annotations"},
        {NO, nil, bold, 0, 0, YES, "Bold while reading"},
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        ProbeView *view = [[ProbeView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
        view->_editMode = cases[i].edit;
        view->_activeAnnotation = cases[i].annotation;
        fonts.target = view;
        if (cases[i].item.action == @selector(modifyFont:)) [fonts modifyFont:cases[i].item];
        else [fonts addFontTrait:cases[i].item];
        CHECK(view.zoomedIn == cases[i].in && view.zoomedOut == cases[i].out,
              "%s: zoomed in %ld and out %ld times, not %ld and %ld", cases[i].name,
              (long)view.zoomedIn, (long)view.zoomedOut, (long)cases[i].in, (long)cases[i].out);
        CHECK(view.changedFont == cases[i].font, "%s: %s on to the change of font", cases[i].name,
              view.changedFont ? "went" : "did not go");
    }
    // A change of font from anything but the font manager does not zoom.
    ProbeView *view = [[ProbeView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    @try {
        [view changeFont:bigger];
        CHECK(view.zoomedIn == 0 && view.zoomedOut == 0 && view.changedFont, "a menu item as sender zoomed");
    } @catch (NSException *e) {
        CHECK(NO, "a menu item as sender raised %s", e.reason.UTF8String);
    }

    // Experiment output, in a panel that is never shown: Bigger and Smaller zoom it wherever the keyboard
    // of the panel is, and no change of font goes on to the document behind.
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 300, 300) styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:YES];
    panel.releasedWhenClosed = NO;
    Behind *behind = [Behind new];
    panel.nextResponder = behind;
    ScrapProbe *scrap = [[ScrapProbe alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    NSButton *button = [NSButton buttonWithTitle:@"" target:nil action:nil];
    [panel.contentView addSubview:scrap];
    [panel.contentView addSubview:button];
    Chain *chain = [Chain new];
    fonts.target = chain;
    struct { NSResponder *start; const char *name; } places[] = {{scrap, "the output"}, {panel, "the panel"}, {button, "a button"}};
    for (size_t i = 0; i < 3; i++) {
        chain.start = places[i].start;
        NSInteger in = scrap.zoomedIn, out = scrap.zoomedOut, changes = behind.changes;
        [fonts modifyFont:bigger]; [fonts modifyFont:bigger]; [fonts modifyFont:smaller]; [fonts addFontTrait:bold];
        CHECK(scrap.zoomedIn - in == 2 && scrap.zoomedOut - out == 1,
              "keyboard on %s: the output zoomed in %ld and out %ld times, not 2 and 1", places[i].name,
              (long)(scrap.zoomedIn - in), (long)(scrap.zoomedOut - out));
        CHECK(behind.changes == changes, "keyboard on %s: %ld changes of font went on to the document behind",
              places[i].name, (long)(behind.changes - changes));
    }
    // Taken out of the panel, the output leaves the panel as it was.
    [scrap removeFromSuperview];
    CHECK(panel.nextResponder == behind, "the panel no longer leads to the document behind after the output left it");
    chain.start = panel;
    NSInteger in = scrap.zoomedIn, changes = behind.changes;
    [fonts modifyFont:bigger];
    CHECK(scrap.zoomedIn == in && behind.changes == changes + 1, "after the output left the panel, Bigger did not go on as before");
    fonts.target = nil;
    return failures ? 1 : 0;
}}
'''
    with TemporaryDirectory(dir='/private/tmp') as t:
        p = Path(t)
        (p/'probe.m').write_text(program, encoding='utf-8')
        env = dict(os.environ, TMPDIR=t + '/')
        built = subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'Quartz',
                                str(p/'probe.m'), '-o', str(p/'probe')], env=env, capture_output=True, text=True)
        if built.returncode:
            broken('the probe did not compile: ' + built.stderr[-1500:])
        return subprocess.run([str(p/'probe')], env=env, capture_output=True, text=True, timeout=120)


# Every menu sends Bigger and Smaller to the font manager, with the tags it reads.
nib_failures = []
nibs = sorted((root/'Resources/Interfaces').glob('*.lproj/MainMenu.nib/designable.nib'))
if len(nibs) < 12:
    broken(f'only {len(nibs)} main menus found')
for nib in nibs:
    text = nib.read_text(encoding='utf-8')
    manager = re.search(r'<customObject id="([^"]+)"[^>]*customClass="NSFontManager"', text)
    for tag in ('3', '4'):
        item = re.search(r'<menuItem [^>]*tag="%s"[^>]*identifier="TSShortcut\.modifyFont:\.%s">.*?</menuItem>' % (tag, tag), text, re.S)
        action = item and re.search(r'<action selector="modifyFont:" target="([^"]+)"', item.group(0))
        if not (manager and action and action.group(1) == manager.group(1)):
            nib_failures.append(f'{nib.parent.parent.name}: font item {tag}')
if nib_failures:
    sys.exit('FAIL: Bigger or Smaller does not go to the font manager in ' + ', '.join(nib_failures))
print(f'PASS: Bigger and Smaller go to the font manager in all {len(nibs)} main menus')

helper, preview, scrap, panel = (path.read_text(encoding='utf-8') for path in (helper_path, preview_path, scrap_path, panel_path))
result = probe(helper, preview, scrap, panel)
if result.returncode != 0:
    print(result.stdout + result.stderr)
    if not probe_check_failed(result):
        broken(f'the probe stopped without a failed check (status {result.returncode})')
    sys.exit('FAIL: Bigger and Smaller in a PDF')
print('PASS: Bigger and Smaller zoom the Preview and the Experiment output, and change a text box being edited')

mutations = {
    'Bigger not read': ('helper', 'case NSSizeUpFontAction: return 1;', 'case NSSizeUpFontAction: return 0;'),
    'Smaller zooms in': ('helper', 'else if (step < 0)\n        [view zoomOut:sender];', 'else if (step < 0)\n        [view zoomIn:sender];'),
    'any sender zooms': ('helper', 'if (![sender isKindOfClass:[NSFontManager class]])\n        return 0;', ''),
    'text box not kept': ('preview', 'if (! textBox && TSFontKeyZoom(self, sender))', 'if (TSFontKeyZoom(self, sender))'),
    'text box outside edit mode kept': ('preview', 'BOOL textBox = _editMode && _activeAnnotation', 'BOOL textBox = _activeAnnotation'),
    'Experiment output not zoomed': ('scrap', '{\n    TSFontKeyZoom(self, sender);\n}', '{\n    (void)sender;\n}'),
    'panel not followed': ('panel', '    responder.nextResponder = window.nextResponder;\n    window.nextResponder = responder;\n', ''),
    'panel left behind': ('panel', '    window.nextResponder = responder.nextResponder;\n    responder.nextResponder = nil;\n', ''),
    'output not followed': ('scrap', 'TSFollowWindowWithResponder(self.window, self.outputResponder);', ''),
    'output leaves no panel': ('scrap', 'TSLeaveWindowResponder(self.window, self.outputResponder);\n    [super viewWillMoveToWindow', '[super viewWillMoveToWindow'),
}
missed = []
for name, (which, old, new) in mutations.items():
    texts = {'helper': helper, 'preview': preview, 'scrap': scrap, 'panel': panel}
    texts[which] = replace_counted(texts[which], old, new, name)
    mutated = probe(texts['helper'], texts['preview'], texts['scrap'], texts['panel'])
    if not require_failed_check(name, mutated):
        print(f'FAIL: mutation {name} was not detected')
        missed.append(name)
        continue
    first = next(line.strip() for line in (mutated.stdout + mutated.stderr).splitlines() if line.lstrip().startswith('FAIL'))
    print(f'PASS: detected mutation {name}: {first}')
if missed:
    sys.exit(1)
