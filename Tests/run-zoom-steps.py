#!/usr/bin/env python3
"""Zoom In and Zoom Out of a PDF go through the magnifications of TSZoomSteps.h: round values whose
neighbors differ by a factor of about 1.1 to 1.25, from 20 % to the largest magnification. The test
builds a probe from the list, from -zoomIn:, -zoomOut:, -zoomToStep:, -doStepper: and -changeScale:
of MyPDFKitView, and from the zoom methods of ScrapPDFKitView (the Experiment output)."""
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
    return ''.join(method(src, s) for s in (
        '- (void)zoomIn: sender', '- (void)zoomOut: sender', '- (void)zoomToStep: (NSInteger)scale',
        '- (void) doStepper: sender', '- (void) changeScale: sender'))


def scrap_methods(src):
    start = src.index('- (NSInteger)experimentZoomStep:(NSInteger)direction')
    return ''.join(method(src, s, start) for s in (
        '- (NSInteger)experimentZoomStep:(NSInteger)direction', '- (BOOL)canZoomIn', '- (BOOL)canZoomOut',
        '- (void)zoomIn:(nullable id)sender', '- (void)zoomOut:(nullable id)sender'))


def probe(steps, preview, scrap, max_scale):
    program = steps.replace('#pragma once', '') + r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#define PDF_MAX_SCALE ''' + max_scale + r'''
#define NEW_PDF_FIT_TO_NONE 4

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

    // The Preview: Zoom In and Zoom Out, and the arrows next to the magnification.
    PreviewProbe *preview = [[PreviewProbe alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    preview.minScaleFactor = 0.1; preview.maxScaleFactor = 40;
    preview.document = Document();
    preview.myDocument = [ProbeDocument new];
    preview->myScale = [NSTextField new]; preview->smyScale = [NSTextField new]; preview->myScale1 = [NSTextField new];
    preview->myStepper = Stepper(); preview->smyStepper = Stepper(); preview->myStepper1 = Stepper();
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
    CHECK(preview->scaleMag == seen && preview->myScale.integerValue == seen && preview->smyScale.integerValue == seen &&
          preview->myScale1.integerValue == seen && preview->myStepper.integerValue == seen,
          "Preview: the fields and arrows do not show %ld", (long)seen);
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

    struct { NSStepper *stepper; NSTextField *field; const char *name; } arrows[] = {
        {preview->myStepper, preview->myScale, "the toolbar"}, {preview->smyStepper, preview->smyScale, "the single window"},
        {preview->myStepper1, preview->myScale1, "the sheet"}};
    for (size_t i = 0; i < 3; i++) {
        preview.scaleFactor = 1.5;
        [preview zoomToStep:150];
        arrows[i].stepper.integerValue = 160;
        [preview doStepper:arrows[i].stepper];
        CHECK(Percent(preview) == 175, "arrows of %s: up from 150 went to %ld, not 175", arrows[i].name, (long)Percent(preview));
        CHECK(arrows[i].stepper.integerValue == 175 && arrows[i].field.integerValue == 175,
              "arrows of %s: show %ld and %ld, not 175", arrows[i].name, (long)arrows[i].stepper.integerValue, (long)arrows[i].field.integerValue);
        arrows[i].stepper.integerValue = 165;
        [preview doStepper:arrows[i].stepper];
        CHECK(Percent(preview) == 150, "arrows of %s: down from 175 went to %ld, not 150", arrows[i].name, (long)Percent(preview));
        // At either end the stepper cannot move: nothing changes, and it shows the magnification again.
        [preview zoomToStep:PDF_MAX_SCALE];
        arrows[i].stepper.integerValue = PDF_MAX_SCALE;
        [preview doStepper:arrows[i].stepper];
        CHECK(Percent(preview) == PDF_MAX_SCALE && arrows[i].stepper.integerValue == PDF_MAX_SCALE,
              "arrows of %s: up at the largest magnification went to %ld", arrows[i].name, (long)Percent(preview));
        [preview zoomToStep:20];
        arrows[i].stepper.integerValue = 20;
        [preview doStepper:arrows[i].stepper];
        CHECK(Percent(preview) == 20, "arrows of %s: down at 20 went to %ld", arrows[i].name, (long)Percent(preview));
    }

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
preview = preview_methods(preview_path.read_text(encoding='utf-8'))
scrap = scrap_methods(scrap_path.read_text(encoding='utf-8'))
found = re.search(r'#define\s+PDF_MAX_SCALE\s+(\d+)', globals_path.read_text(encoding='utf-8'))
if not found:
    broken('no PDF_MAX_SCALE in globals.h')
max_scale = found.group(1)

result = probe(steps, preview, scrap, max_scale)
print(result.stdout, end='')
if result.returncode:
    if not require_failed_check('none', result):
        broken(f'the probe stopped without a failed check (status {result.returncode})')
    sys.exit('FAIL: Zoom In and Zoom Out of a PDF')
print('PASS: Zoom In, Zoom Out and the magnification arrows go through the magnifications of TSZoomSteps.h')

mutations = {
    'a step too large': ('steps', ' 110, 125, 150,', ' 110, 150,'),
    'no tolerance on Zoom In': ('steps', 'if (step > percent + 0.5 && step >= least)', 'if (step > percent && step >= least)'),
    'arrows reversed': ('preview', '(arrow > shown) ? 1 : -1', '(arrow > shown) ? -1 : 1'),
    'Experiment beyond its largest magnification': ('scrap', 'self.maxScaleFactor * 100.0', 'PDF_MAX_SCALE'),
}
missed = []
for name, (which, old, new) in mutations.items():
    texts = {'steps': steps, 'preview': preview, 'scrap': scrap}
    texts[which] = replace_counted(texts[which], old, new, name)
    mutated = probe(texts['steps'], texts['preview'], texts['scrap'], max_scale)
    if not require_failed_check(name, mutated):
        print(f'FAIL: mutation {name} was not detected')
        missed.append(name)
        continue
    first = next(line.strip() for line in (mutated.stdout + mutated.stderr).splitlines() if line.lstrip().startswith('FAIL'))
    print(f'PASS: detected mutation {name}: {first}')
if missed:
    sys.exit(1)
