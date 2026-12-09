#!/usr/bin/env python3
"""The commands of Preview › Magnification stay in the Experiment panels. The panels cannot be the
main window, so a command that no part of a panel takes goes on to the document window behind.
In the source panel the commands are off, as in the source window of a document; in the output
panel Zoom In, Zoom Out, Zoom to Content and Zoom to Content Width zoom the output and the other
magnifications are off. Both hold wherever the keyboard of the panel is: on the text or the
output, on the panel itself (as when it first opens), or on a button.

A probe puts the code of TSExperimentPanelResponder.h, ScrapTextView.m and ScrapPDFKitView.m
into panels that are never shown, with a responder standing for the document behind after each
panel, and sends each command of the menu along the real responder chain."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re, subprocess, os, sys
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check

root = Path(__file__).resolve().parent.parent
panel_path = root/'Sources/Preview/TSExperimentPanelResponder.h'
source_path = root/'Sources/Editor/ScrapTextView.m'
output_path = root/'Sources/Preview/ScrapPDFKitView.m'
menu_path = root/'Resources/Interfaces/Base.lproj/MainMenu.nib/designable.nib'


def body(src, signature):
    start = src.index(signature)
    open_brace = src.index('{', start)
    depth = 0
    for i in range(open_brace, len(src)):
        depth += {'{': 1, '}': -1}.get(src[i], 0)
        if depth == 0:
            return src[open_brace + 1:i]
    broken(f'no end of {signature}')


def class_text(src, name):
    a = src.index(f'@interface {name}')
    b = src.index('@end', src.index(f'@implementation {name}')) + 4
    return src[a:b]


def source_parts(src):
    """The source panel's responder, and how ScrapTextView puts it after the panel and takes it away."""
    will = '- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow {' + \
        body(src, '- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow') + '}\n'
    did = body(src, '- (void)viewDidMoveToWindow')
    follow = did[did.index('[super viewDidMoveToWindow];') + len('[super viewDidMoveToWindow];'):did.index('NSNotificationCenter *center')]
    dealloc = body(src, '- (void)dealloc')
    leave = next(line for line in dealloc.splitlines() if 'sourceResponder' in line)
    methods = will + '- (void)viewDidMoveToWindow { [super viewDidMoveToWindow];' + follow + '}\n' + \
        '- (void)dealloc {' + leave + '}\n'
    return class_text(src, 'TSExperimentSourceResponder'), methods


def output_parts(src):
    methods = ''
    for signature in ('- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow', '- (void)followOutputResponder'):
        methods += signature + ' {' + body(src, signature) + '}\n'
    # The part of -[ScrapPDFKitView validateMenuItem:] for Zoom In and Zoom Out.
    validate = body(src, '- (BOOL)validateMenuItem:(NSMenuItem *)item\n{\n    // Zoom In')
    zooms = validate[:validate.index('if (item.action == @selector(changePreviewAppearance:))')]
    methods += '- (BOOL)validateMenuItem:(NSMenuItem *)item {' + zooms + 'return YES; }\n'
    return class_text(src, 'TSExperimentOutputResponder').replace('ScrapPDFKitView', 'OutputProbe'), methods


def probe(panel, source, output):
    source_responder, source_methods = source_parts(source)
    output_responder, output_methods = output_parts(output)
    program = '#import <Quartz/Quartz.h>\n' + panel.replace('#pragma once', '') + r'''
// Stands in for TSFontKeyZoom.h, which the output's responder uses for Bigger and Smaller.
static inline BOOL TSFontKeyZoom(PDFView *view, id _Nullable sender) { return NO; }

''' + source_responder + r'''
@interface SourceProbe : NSTextView
@property (nonatomic, strong, nullable) TSExperimentSourceResponder *sourceResponder;
@end
@implementation SourceProbe
''' + source_methods + r'''
@end

@interface OutputProbe : PDFView
@property NSInteger zoomedIn, zoomedOut, contentZooms, contentWidthZooms;
- (void)zoomToContentWidthOnly:(BOOL)widthOnly;
@end
''' + output_responder + r'''
@interface OutputProbe ()
@property (nonatomic, strong, nullable) TSExperimentOutputResponder *outputResponder;
@end
@implementation OutputProbe
- (void)zoomIn:(id)sender { self.zoomedIn++; }
- (void)zoomOut:(id)sender { self.zoomedOut++; }
- (void)zoomToContentWidthOnly:(BOOL)widthOnly { if (widthOnly) self.contentWidthZooms++; else self.contentZooms++; }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; [self followOutputResponder]; }
''' + output_methods + r'''
@end

// The document window behind a panel: what came after the panel before.
@interface Behind : NSResponder <NSMenuItemValidation>
@property NSInteger commands;
@end
@implementation Behind
- (void)changePDFViewSize:(id)sender { self.commands++; }
- (void)zoomIn:(id)sender { self.commands++; }
- (void)zoomOut:(id)sender { self.commands++; }
- (void)zoomToContent:(id)sender { self.commands++; }
- (void)zoomToContentWidth:(id)sender { self.commands++; }
- (BOOL)validateMenuItem:(NSMenuItem *)item { return YES; }
@end

static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

// The object the menu item goes to from where the keyboard is: the first responder along the
// chain that takes the command, as the application looks for it in the key window.
static id Target(NSResponder *start, SEL action) {
    for (NSResponder *r = start; r != nil; r = r.nextResponder)
        if ([r respondsToSelector:action]) return r;
    return nil;
}

static BOOL Enabled(NSResponder *start, SEL action, NSInteger tag) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""];
    item.tag = tag;
    id target = Target(start, action);
    if (target == nil) return NO;
    if ([target respondsToSelector:@selector(validateMenuItem:)]) return [target validateMenuItem:item];
    return YES;
}

static NSPanel *Panel(Behind *behind) {
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 300, 300) styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:YES];
    panel.releasedWhenClosed = NO;
    panel.nextResponder = behind;
    return panel;
}

int main(void) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    [NSApplication sharedApplication];
    struct { SEL action; NSInteger tag; const char *name; } commands[] = {
        {@selector(changePDFViewSize:), 1, "Actual Size"}, {@selector(changePDFViewSize:), 3, "Fit to Window"},
        {@selector(changePDFViewSize:), 6, "Fit to Content Width"}, {@selector(zoomIn:), 0, "Zoom In"},
        {@selector(zoomOut:), 0, "Zoom Out"}, {@selector(zoomToContent:), 0, "Zoom to Content"},
        {@selector(zoomToContentWidth:), 0, "Zoom to Content Width"},
    };
    const size_t count = sizeof commands / sizeof commands[0];

    // Source panel: every command is off and none reaches the document behind.
    Behind *sourceBehind = [Behind new];
    NSPanel *sourcePanel = Panel(sourceBehind);
    SourceProbe *text = [[SourceProbe alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    NSButton *sourceButton = [NSButton buttonWithTitle:@"" target:nil action:nil];
    [sourcePanel.contentView addSubview:text];
    [sourcePanel.contentView addSubview:sourceButton];
    struct { NSResponder *start; const char *name; } sourcePlaces[] = {{text, "the text"}, {sourcePanel, "the panel"}, {sourceButton, "a button"}};
    for (size_t p = 0; p < 3; p++)
        for (size_t i = 0; i < count; i++) {
            CHECK(!Enabled(sourcePlaces[p].start, commands[i].action, commands[i].tag),
                  "source panel, keyboard on %s: %s is on", sourcePlaces[p].name, commands[i].name);
            [sourcePlaces[p].start tryToPerform:commands[i].action with:nil];
        }
    CHECK(sourceBehind.commands == 0, "source panel: %ld commands went on to the document behind", (long)sourceBehind.commands);
    [text removeFromSuperview];
    CHECK(sourcePanel.nextResponder == sourceBehind, "the source panel no longer leads to the document behind after the text left it");

    // Output panel: the zooms zoom the output, the magnifications are off, nothing reaches the document behind.
    Behind *outputBehind = [Behind new];
    NSPanel *outputPanel = Panel(outputBehind);
    OutputProbe *output = [[OutputProbe alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    PDFDocument *pdf = [PDFDocument new];
    [pdf insertPage:[PDFPage new] atIndex:0];
    output.document = pdf;
    output.autoScales = NO;
    output.scaleFactor = 1;
    NSButton *outputButton = [NSButton buttonWithTitle:@"" target:nil action:nil];
    [outputPanel.contentView addSubview:output];
    [outputPanel.contentView addSubview:outputButton];
    struct { NSResponder *start; const char *name; } outputPlaces[] = {{output, "the output"}, {outputPanel, "the panel"}, {outputButton, "a button"}};
    for (size_t p = 0; p < 3; p++) {
        for (size_t i = 0; i < count; i++) {
            BOOL size = commands[i].action == @selector(changePDFViewSize:);
            CHECK(Enabled(outputPlaces[p].start, commands[i].action, commands[i].tag) == !size,
                  "output panel, keyboard on %s: %s is %s", outputPlaces[p].name, commands[i].name, size ? "on" : "off");
        }
        NSInteger in = output.zoomedIn, out = output.zoomedOut, content = output.contentZooms, width = output.contentWidthZooms;
        for (size_t i = 0; i < count; i++)
            [outputPlaces[p].start tryToPerform:commands[i].action with:nil];
        CHECK(output.zoomedIn - in == 1 && output.zoomedOut - out == 1 && output.contentZooms - content == 1 &&
              output.contentWidthZooms - width == 1,
              "output panel, keyboard on %s: zoomed in %ld, out %ld, to content %ld and to content width %ld times, not once each",
              outputPlaces[p].name, (long)(output.zoomedIn - in), (long)(output.zoomedOut - out),
              (long)(output.contentZooms - content), (long)(output.contentWidthZooms - width));
    }
    CHECK(outputBehind.commands == 0, "output panel: %ld commands went on to the document behind", (long)outputBehind.commands);
    // At the largest and smallest magnification, Zoom In and Zoom Out are off wherever the keyboard is.
    output.scaleFactor = output.maxScaleFactor;
    for (size_t p = 0; p < 3; p++)
        CHECK(!Enabled(outputPlaces[p].start, @selector(zoomIn:), 0), "output panel at the largest magnification, keyboard on %s: Zoom In is on", outputPlaces[p].name);
    output.scaleFactor = output.minScaleFactor;
    for (size_t p = 0; p < 3; p++)
        CHECK(!Enabled(outputPlaces[p].start, @selector(zoomOut:), 0), "output panel at the smallest magnification, keyboard on %s: Zoom Out is on", outputPlaces[p].name);
    output.scaleFactor = 1;
    // With no output yet, the zooms are off too, wherever the keyboard is.
    output.document = nil;
    for (size_t p = 0; p < 3; p++)
        for (size_t i = 0; i < count; i++)
            CHECK(!Enabled(outputPlaces[p].start, commands[i].action, commands[i].tag),
                  "output panel with no output, keyboard on %s: %s is on", outputPlaces[p].name, commands[i].name);
    [output removeFromSuperview];
    CHECK(outputPanel.nextResponder == outputBehind, "the output panel no longer leads to the document behind after the output left it");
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


panel, source, output = (path.read_text(encoding='utf-8') for path in (panel_path, source_path, output_path))

# The commands of Preview › Magnification are those the panels keep.
menu = menu_path.read_text(encoding='utf-8')
start = menu.index('<menu key="submenu" title="Magnification"')
submenu = menu[start:menu.index('</menu>', start)]
actions = sorted(set(re.findall(r'<action selector="([^"]+)"', submenu)))
helper = body(panel, 'static inline BOOL TSIsPreviewMagnificationAction(SEL _Nullable action)')
kept = sorted(set(re.findall(r'@selector\(([^)]+)\)', helper)))
if actions != kept:
    sys.exit(f'FAIL: Preview › Magnification has {actions}, the panels keep {kept}')
print(f'PASS: the panels keep the {len(actions)} commands of Preview › Magnification')

result = probe(panel, source, output)
if result.returncode != 0:
    print(result.stdout + result.stderr)
    if not probe_check_failed(result):
        broken(f'the probe stopped without a failed check (status {result.returncode})')
    sys.exit('FAIL: Preview › Magnification in the Experiment panels')
print('PASS: in the Experiment panels Preview › Magnification is off in the source and zooms the output, never the document behind')

mutations = {
    'source command on': ('source', 'return ! TSIsPreviewMagnificationAction(item.action);', 'return YES;'),
    'source panel not followed': ('source', 'TSFollowWindowWithResponder(self.window, self.sourceResponder);', ''),
    'source panel left behind': ('source', 'TSLeaveWindowResponder(self.window, self.sourceResponder);\n    [super viewWillMoveToWindow', '[super viewWillMoveToWindow'),
    'a command not kept': ('panel', ' || action == @selector(zoomToContent:)', ''),
    'output Zoom In not kept': ('output', '- (void)zoomIn:(nullable id)sender { [self.output zoomIn:sender]; }\n', ''),
    'output Zoom to Content swapped': ('output', '[self.output zoomToContentWidthOnly:NO]; }', '[self.output zoomToContentWidthOnly:YES]; }'),
    'output size on': ('output', 'if (item.action == @selector(changePDFViewSize:))\n        return NO;', ''),
    'output without output on': ('output', '    return output.document != nil;\n}\n@end', '    return YES;\n}\n@end'),
    'output view zooms with no output': ('output', 'return self.document != nil && self.canZoomIn;', 'return self.canZoomIn;'),
    'output panel ignores the limit': ('output', 'return [output validateMenuItem:item];', 'return output.document != nil;'),
    'output panel not followed': ('output', 'TSFollowWindowWithResponder(self.window, self.outputResponder);', ''),
    'panel chain broken': ('panel', '    responder.nextResponder = window.nextResponder;\n    window.nextResponder = responder;\n', '    window.nextResponder = responder;\n'),
}
missed = []
for name, (which, old, new) in mutations.items():
    texts = {'panel': panel, 'source': source, 'output': output}
    texts[which] = replace_counted(texts[which], old, new, name)
    mutated = probe(texts['panel'], texts['source'], texts['output'])
    if not require_failed_check(name, mutated):
        print(f'FAIL: mutation {name} was not detected')
        missed.append(name)
        continue
    first = next(line.strip() for line in (mutated.stdout + mutated.stderr).splitlines() if line.lstrip().startswith('FAIL'))
    print(f'PASS: detected mutation {name}: {first}')
if missed:
    sys.exit(1)
