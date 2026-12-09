#!/usr/bin/env python3
"""Zoom In and Zoom Out of a PDF go through the magnifications of TSZoomSteps.h: round values whose
neighbors differ by a factor of about 1.1 to 1.25, from 20 % to the largest magnification. The test
builds a probe from the list, from -zoomIn:, -zoomOut:, -zoomToStep:, -doStepper: and -changeScale:
of MyPDFKitView, and from the zoom methods of ScrapPDFKitView (the Experiment output). The arrows
beside the magnification only tell a direction and act on the part of the window used last; every
one of them is prepared when the view loads, and nothing else sets their value."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re, subprocess, os, sys
from mutation_outcome import broken, replace_counted, require_failed_check

root = Path(__file__).resolve().parent.parent
steps_path = root/'Sources/Preview/TSZoomSteps.h'
preview_path = root/'Sources/Preview/MyPDFKitView.m'
scrap_path = root/'Sources/Preview/ScrapPDFKitView.m'
globals_path = root/'Sources/App/globals.h'


def method(src, signature, start=0):
    """The method that starts with `signature`, from its signature to its closing brace."""
    a = src.index(signature, start)
    open_brace = src.index('{', a)
    depth = 0
    for i in range(open_brace, len(src)):
        depth += {'{': 1, '}': -1}.get(src[i], 0)
        if depth == 0:
            return src[a:i + 1] + '\n'
    broken(f'no end of {signature}')


def preview_methods(src):
    return ''.join(method(src, s).replace('MyPDFKitView', 'PreviewProbe') for s in (
        '- (void)zoomIn: sender', '- (void)zoomOut: sender', '- (void)zoomToStep: (NSInteger)scale',
        '- (void) doStepper: sender', '- (void) changeScale: sender'))


def scrap_methods(src):
    start = src.index('- (NSInteger)experimentZoomStep:(NSInteger)direction')
    return ''.join(method(src, s, start) for s in (
        '- (NSInteger)experimentZoomStep:(NSInteger)direction', '- (BOOL)canZoomIn', '- (BOOL)canZoomOut',
        '- (void)zoomIn:(nullable id)sender', '- (void)zoomOut:(nullable id)sender'))


def probe(steps, preview, scrap, max_scale, fit_none, fit_content):
    program = steps.replace('#pragma once', '') + r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#define PDF_MAX_SCALE ''' + max_scale + r'''
#define NEW_PDF_FIT_TO_NONE ''' + fit_none + r'''
#define NEW_PDF_FIT_TO_CONTENT_WIDTH ''' + fit_content + r'''

@interface ProbeWindow : NSObject
@property (weak, nullable) PDFView *activeView;
@end
@implementation ProbeWindow
@end

@interface ProbeDocument : NSObject
- (nullable NSWindow *)magnificationPanel;
@end
@implementation ProbeDocument
- (nullable NSWindow *)magnificationPanel { return nil; }
@end

// The fields and steppers of the magnification in the toolbar, the single window and the sheet.
@interface PreviewProbe : PDFView {
@public
    NSTextField *myScale, *smyScale, *myScale1;
    NSStepper *myStepper, *smyStepper, *myStepper1;
    NSInteger scaleMag, resizeOption;
}
@property (nullable) ProbeDocument *myDocument;
@property (nullable) ProbeWindow *myPDFWindow;
@end
@implementation PreviewProbe
- (void)cleanupMarqueeKeepingPinnedLinkPreview { }
''' + preview + r'''
@end

@interface ScrapProbe : PDFView
@end
@implementation ScrapProbe
''' + scrap + r'''
@end

static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

static PDFDocument *Document(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 200, 300);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(context, NULL);
    CGPDFContextEndPage(context);
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataConsumerRelease(consumer);
    return [[PDFDocument alloc] initWithData:data];
}

static NSStepper *Stepper(void) {
    NSStepper *stepper = [NSStepper new];
    stepper.minValue = 20; stepper.maxValue = PDF_MAX_SCALE; stepper.increment = 10;
    return stepper;
}

static NSInteger Percent(PDFView *view) { return lround(view.scaleFactor * 100.0); }

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];

    // The list: round values from 20 % to the largest magnification, each a similar step from the last.
    CHECK(TSZoomSteps[0] == 20, "the list starts at %ld, not 20", (long)TSZoomSteps[0]);
    CHECK(TSZoomSteps[TSZoomStepCount - 1] == PDF_MAX_SCALE, "the list ends at %ld, not %d",
          (long)TSZoomSteps[TSZoomStepCount - 1], PDF_MAX_SCALE);
    for (NSUInteger i = 0; i < TSZoomStepCount; i++) {
        CHECK(TSZoomSteps[i] % 5 == 0, "%ld is not a round magnification", (long)TSZoomSteps[i]);
        if (i == 0) continue;
        double ratio = (double)TSZoomSteps[i] / TSZoomSteps[i - 1];
        CHECK(ratio >= 1.09 && ratio <= 1.26, "%ld to %ld is a step of %.3f", (long)TSZoomSteps[i - 1], (long)TSZoomSteps[i], ratio);
    }

    // From each value of the list: in to the next, out to the one before, and back again.
    for (NSUInteger i = 0; i < TSZoomStepCount; i++) {
        NSInteger here = TSZoomSteps[i];
        NSInteger in = TSZoomStep(here, 1, 20, PDF_MAX_SCALE), out = TSZoomStep(here, -1, 20, PDF_MAX_SCALE);
        CHECK(in == (i + 1 < TSZoomStepCount ? TSZoomSteps[i + 1] : NSNotFound), "Zoom In from %ld goes to %ld", (long)here, (long)in);
        CHECK(out == (i > 0 ? TSZoomSteps[i - 1] : NSNotFound), "Zoom Out from %ld goes to %ld", (long)here, (long)out);
        if (in != NSNotFound)
            CHECK(TSZoomStep(in, -1, 20, PDF_MAX_SCALE) == here, "Zoom In and Zoom Out from %ld do not come back", (long)here);
    }
    // Between two values, and within half a percent of one.
    struct { double from; NSInteger direction; double least, most; NSInteger to; } cases[] = {
        {87.3, 1, 20, 2000, 90}, {87.3, -1, 20, 2000, 80}, {100.4, 1, 20, 2000, 110}, {100.4, -1, 20, 2000, 90},
        {109.6, 1, 20, 2000, 125}, {110.4, -1, 20, 2000, 100}, {15, 1, 20, 2000, 20}, {15, -1, 10, 2000, NSNotFound},
        {2400, -1, 20, 2000, 2000}, {2400, 1, 20, 2400, NSNotFound},
        {100, 1, 20, 100, NSNotFound}, {100, 1, 20, 105, NSNotFound}, {100, 1, 130, 2000, 150}, {100, -1, 20, 60, 60},
        {100, -1, 95, 2000, NSNotFound}, {100, 0, 20, 2000, NSNotFound},
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        NSInteger to = TSZoomStep(cases[i].from, cases[i].direction, cases[i].least, cases[i].most);
        CHECK(to == cases[i].to, "from %.1f, direction %ld, within %.0f to %.0f: %ld, not %ld", cases[i].from,
              (long)cases[i].direction, cases[i].least, cases[i].most, (long)to, (long)cases[i].to);
    }

    // The Preview: Zoom In and Zoom Out, and the arrows beside the magnification. Two parts of a
    // window that is never shown; the arrows are connected to the first part.
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 300) styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    ProbeWindow *previewWindow = [ProbeWindow new];
    NSTextField *myScale = [NSTextField new], *smyScale = [NSTextField new], *myScale1 = [NSTextField new];
    NSStepper *myStepper = [NSStepper new], *smyStepper = [NSStepper new], *myStepper1 = [NSStepper new];
    for (NSStepper *arrows in @[myStepper, smyStepper, myStepper1]) {
        arrows.minValue = 20; arrows.maxValue = 1000; arrows.increment = 10; arrows.integerValue = 20;  // as in the nib
        TSPrepareZoomStepper(arrows);
    }
    PreviewProbe *parts[2];
    for (int i = 0; i < 2; i++) {
        PreviewProbe *part = [[PreviewProbe alloc] initWithFrame:NSMakeRect(300 * i, 0, 300, 300)];
        part.minScaleFactor = 0.1; part.maxScaleFactor = 40;
        part.document = Document();
        part.myDocument = [ProbeDocument new];
        part.myPDFWindow = previewWindow;
        part->myScale = myScale; part->myScale1 = myScale1; part->myStepper = myStepper; part->myStepper1 = myStepper1;
        if (i == 0) { part->smyScale = smyScale; part->smyStepper = smyStepper; }
        [window.contentView addSubview:part];
        parts[i] = part;
    }
    PreviewProbe *preview = parts[0];
    preview.scaleFactor = 1;
    NSInteger seen = 100, count = 0;
    while (count < 100) {
        [preview zoomIn:nil];
        if (Percent(preview) == seen) break;
        CHECK(Percent(preview) == TSZoomStep(seen, 1, 20, PDF_MAX_SCALE), "Preview: Zoom In from %ld went to %ld", (long)seen, (long)Percent(preview));
        seen = Percent(preview); count++;
    }
    CHECK(seen == PDF_MAX_SCALE && count == 18, "Preview: Zoom In from 100 stopped at %ld after %ld steps, not %d after 18",
          (long)seen, (long)count, PDF_MAX_SCALE);
    CHECK(preview->scaleMag == seen && myScale.integerValue == seen && smyScale.integerValue == seen && myScale1.integerValue == seen,
          "Preview: the fields do not show %ld", (long)seen);
    count = 0;
    while (count < 100) {
        [preview zoomOut:nil];
        if (Percent(preview) == seen) break;
        seen = Percent(preview); count++;
    }
    CHECK(seen == 20 && count == 28, "Preview: Zoom Out stopped at %ld after %ld steps, not 20 after 28", (long)seen, (long)count);
    preview.scaleFactor = 0.873;
    [preview zoomIn:nil];
    CHECK(Percent(preview) == 90, "Preview: Zoom In from 87.3 %% went to %ld, not 90", (long)Percent(preview));
    preview.scaleFactor = 0.873;
    [preview zoomOut:nil];
    CHECK(Percent(preview) == 80, "Preview: Zoom Out from 87.3 %% went to %ld, not 80", (long)Percent(preview));
    // At either end the magnification stays, and it becomes fixed, as with any zoom.
    struct { CGFloat scale; BOOL in; NSInteger expected; } ends[] = {{20, YES, 2000}, {0.2, NO, 20}, {0.15, NO, 20}};
    for (size_t i = 0; i < sizeof ends / sizeof ends[0]; i++) {
        preview.scaleFactor = ends[i].scale;
        preview->resizeOption = NEW_PDF_FIT_TO_CONTENT_WIDTH;
        if (ends[i].in) [preview zoomIn:nil]; else [preview zoomOut:nil];
        CHECK(Percent(preview) == ends[i].expected && preview->resizeOption == NEW_PDF_FIT_TO_NONE,
              "Preview: %s at %.0f %% went to %ld with the choice %ld, not %ld and fixed", ends[i].in ? "Zoom In" : "Zoom Out",
              ends[i].scale * 100, (long)Percent(preview), (long)preview->resizeOption, (long)ends[i].expected);
    }

    // A magnification that fits the window becomes fixed even when the zoom keeps the same value:
    // a page 200 points wide fits a part 260 points wide at exactly 125 %.
    PreviewProbe *fitting = [[PreviewProbe alloc] initWithFrame:NSMakeRect(0, 0, 260, 300)];
    fitting.minScaleFactor = 0.1; fitting.maxScaleFactor = 40;
    fitting.document = Document();
    fitting->myScale = [NSTextField new];
    [window.contentView addSubview:fitting];
    fitting.autoScales = YES;
    [fitting layoutDocumentView];
    if (fabs(fitting.scaleFactor - 1.25) > 1e-9) {
        printf("ERROR: the fitted page is at %.6f, not 1.25\n", fitting.scaleFactor);
        return 3;
    }
    [fitting zoomToStep:125];
    CHECK(!fitting.autoScales && fitting->resizeOption == NEW_PDF_FIT_TO_NONE && Percent(fitting) == 125,
          "Preview: zooming to the fitted 125 %% left the window fitting (%ld %%)", (long)Percent(fitting));
    [fitting removeFromSuperview];

    // The arrows: up and down go through the list on the part used last, whatever the fields show.
    struct { NSStepper *stepper; const char *name; } arrows[] = {{myStepper, "the toolbar"}, {smyStepper, "the single window"}, {myStepper1, "the sheet"}};
    for (size_t i = 0; i < 3; i++) {
        for (int active = 0; active < 2; active++) {
            PreviewProbe *used = parts[active], *other = parts[1 - active];
            previewWindow.activeView = used;
            other.scaleFactor = 1; used.scaleFactor = 1.5;
            myScale.integerValue = smyScale.integerValue = myScale1.integerValue = 100;  // shown for the other part, or being typed
            arrows[i].stepper.integerValue = 2;
            [parts[0] doStepper:arrows[i].stepper];
            CHECK(Percent(used) == 175 && Percent(other) == 100, "arrows of %s, part %d used: up from 150 made %ld and the other part %ld, not 175 and 100",
                  arrows[i].name, active + 1, (long)Percent(used), (long)Percent(other));
            CHECK(arrows[i].stepper.integerValue == 1, "arrows of %s: rest at %ld, not 1", arrows[i].name, (long)arrows[i].stepper.integerValue);
            arrows[i].stepper.integerValue = 0;
            [parts[0] doStepper:arrows[i].stepper];
            arrows[i].stepper.integerValue = 0;
            [parts[0] doStepper:arrows[i].stepper];
            CHECK(Percent(used) == 125 && Percent(other) == 100, "arrows of %s, part %d used: down twice from 175 made %ld, not 125",
                  arrows[i].name, active + 1, (long)Percent(used));
            arrows[i].stepper.integerValue = 1;
            [parts[0] doStepper:arrows[i].stepper];
            CHECK(Percent(used) == 125, "arrows of %s: a stepper at rest zoomed to %ld", arrows[i].name, (long)Percent(used));
        }
    }
    // A part in another window is not the one the arrows act on.
    PreviewProbe *elsewhere = [[PreviewProbe alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    previewWindow.activeView = elsewhere;
    parts[0].scaleFactor = 1; elsewhere.scaleFactor = 1;
    myStepper.integerValue = 2;
    [parts[0] doStepper:myStepper];
    CHECK(Percent(parts[0]) == 110 && Percent(elsewhere) == 100, "arrows with the part used last in another window: %ld and %ld, not 110 and 100",
          (long)Percent(parts[0]), (long)Percent(elsewhere));

    // The Experiment output: the same magnifications, within those of the view.
    ScrapProbe *scrap = [[ScrapProbe alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    scrap.document = Document();
    scrap.minScaleFactor = 0.25; scrap.maxScaleFactor = 8;
    scrap.scaleFactor = 1;
    [scrap zoomIn:nil];
    CHECK(Percent(scrap) == 110, "Experiment: Zoom In from 100 went to %ld, not 110", (long)Percent(scrap));
    [scrap zoomOut:nil]; [scrap zoomOut:nil];
    CHECK(Percent(scrap) == 90, "Experiment: Zoom Out twice from 110 went to %ld, not 90", (long)Percent(scrap));
    scrap.scaleFactor = 7;
    CHECK(scrap.canZoomIn, "Experiment: Zoom In is off at 700");
    [scrap zoomIn:nil];
    CHECK(Percent(scrap) == 800 && !scrap.canZoomIn, "Experiment: at %ld Zoom In is %s", (long)Percent(scrap), scrap.canZoomIn ? "on" : "off");
    [scrap zoomIn:nil];
    CHECK(Percent(scrap) == 800, "Experiment: Zoom In beyond the largest magnification went to %ld", (long)Percent(scrap));
    scrap.scaleFactor = 0.3;
    [scrap zoomOut:nil];
    CHECK(Percent(scrap) == 25 && !scrap.canZoomOut, "Experiment: Zoom Out from 30 went to %ld, Zoom Out %s",
          (long)Percent(scrap), scrap.canZoomOut ? "on" : "off");
    // A limit of the view that is a value of the list once multiplied by 100 is still reached.
    scrap.minScaleFactor = 1.1; scrap.maxScaleFactor = 8;
    scrap.scaleFactor = 1.25;
    CHECK(scrap.canZoomOut, "Experiment: with the smallest magnification 1.1, Zoom Out is off at 125");
    [scrap zoomOut:nil];
    CHECK(Percent(scrap) == 110 && !scrap.canZoomOut, "Experiment: with the smallest magnification 1.1, Zoom Out from 125 went to %ld", (long)Percent(scrap));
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


steps = steps_path.read_text(encoding='utf-8')
preview_source = preview_path.read_text(encoding='utf-8')
preview = preview_methods(preview_source)
scrap = scrap_methods(scrap_path.read_text(encoding='utf-8'))
globals_text = globals_path.read_text(encoding='utf-8')
found = [re.search(pattern, globals_text) for pattern in
         (r'#define\s+PDF_MAX_SCALE\s+(\d+)', r'NEW_PDF_FIT_TO_NONE\s*=\s*(\d+)', r'NEW_PDF_FIT_TO_CONTENT_WIDTH\s*=\s*(\d+)')]
if not all(found):
    broken('PDF_MAX_SCALE or a choice of magnification is missing in globals.h')
max_scale, fit_none, fit_content = (f.group(1) for f in found)


def arrows_failures(src):
    """The arrows of a Preview are prepared when it loads, and nothing else sets their value."""
    failures = []
    awake = method(src, '- (void)awakeFromNib')
    for name in ('myStepper', 'smyStepper', 'myStepper1'):
        if f'TSPrepareZoomStepper({name});' not in awake:
            failures.append(f'the arrows {name} are not prepared when the Preview loads')
    live = re.sub(r'/\*.*?\*/', '', src, flags=re.S)
    live = re.sub(r'//[^\n]*', '', live)
    for setter in re.findall(r'\[\s*(?:myStepper1?|smyStepper)\s+set\w+Value:[^\]]*\]', live):
        failures.append(f'the arrows are set to a value: {setter}')
    return failures


def run_all(texts, source):
    for failure in arrows_failures(source):
        return subprocess.CompletedProcess([], 1, 'FAIL: ' + failure + '\n', '')
    return probe(texts['steps'], texts['preview'], texts['scrap'], max_scale, fit_none, fit_content)


result = run_all({'steps': steps, 'preview': preview, 'scrap': scrap}, preview_source)
print(result.stdout, end='')
if result.returncode:
    if not require_failed_check('none', result):
        broken(f'the probe stopped without a failed check (status {result.returncode})')
    sys.exit('FAIL: Zoom In and Zoom Out of a PDF')
print('PASS: Zoom In, Zoom Out and the magnification arrows go through the magnifications of TSZoomSteps.h')

mutations = {
    'a step too large': ('steps', ' 110, 125, 150,', ' 110, 150,'),
    'no tolerance on Zoom In': ('steps', 'if (step > percent + 0.5 && step + 1e-6 >= least)', 'if (step > percent && step + 1e-6 >= least)'),
    'exact smallest magnification': ('steps', 'return step + 1e-6 >= least ? step : NSNotFound;', 'return step >= least ? step : NSNotFound;'),
    'arrows reversed': ('steps', 'return value > 1 ? 1 : value < 1 ? -1 : 0;', 'return value > 1 ? -1 : value < 1 ? 1 : 0;'),
    'arrows not back at rest': ('steps', '    arrows.integerValue = 1;\n    return value', '    return value'),
    'arrows on the first part': ('preview', 'PreviewProbe	*part = (PreviewProbe *)self.myPDFWindow.activeView;', 'PreviewProbe	*part = self;'),
    'ends not fixed': ('preview', '\t\tscale = MAX(20, MIN(lround(self.scaleFactor * 100.0), PDF_MAX_SCALE));', '\t\treturn;'),
    'fitting kept at the same magnification': ('preview', '\t[self setAutoScales: NO];\n\t[self setScaleFactor: magSize];', '\t[self setScaleFactor: magSize];'),
    'Experiment beyond its largest magnification': ('scrap', 'self.maxScaleFactor * 100.0', 'PDF_MAX_SCALE'),
    'single-window arrows not prepared': ('source', '    TSPrepareZoomStepper(smyStepper);\n', ''),
    'arrows set to the magnification': ('source', '\t[smyScale setIntegerValue:scale];\n\t[myScale1 setIntegerValue:scale];', '\t[smyScale setIntegerValue:scale];\n\t[smyStepper setIntegerValue:scale];\n\t[myScale1 setIntegerValue:scale];'),
}
missed = []
for name, (which, old, new) in mutations.items():
    texts = {'steps': steps, 'preview': preview, 'scrap': scrap}
    source = preview_source
    if which == 'source':
        source = replace_counted(source, old, new, name)
    else:
        texts[which] = replace_counted(texts[which], old, new, name)
    mutated = run_all(texts, source)
    if not require_failed_check(name, mutated):
        print(f'FAIL: mutation {name} was not detected')
        missed.append(name)
        continue
    first = next(line.strip() for line in (mutated.stdout + mutated.stderr).splitlines() if line.lstrip().startswith('FAIL'))
    print(f'PASS: detected mutation {name}: {first}')
if missed:
    sys.exit(1)
