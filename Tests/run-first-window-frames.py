#!/usr/bin/env python3
"""Check the frames of the first source window and its preview, before any frame of theirs is saved (#115).

The source window took the frame of its nib, 591 points wide: too narrow for its default toolbar, whose
Templates item, named in the manual's first steps, went under the overflow button. A window with no saved
frame (Settings: remember the position) now takes TSFirstSourceFrame, wide enough for every item of the
default toolbar in every language (767 points in German and Spanish, measured on real windows of 6.01),
and its preview TSFirstPreviewFrame beside it. They are given once the toolbar is there, which would
otherwise make them taller (#71).

TSSavedFrame.h is compiled unchanged and its frames checked on the visible frames of common screens; the
calls in setupFromPreferences and setupToolbar are read from the sources. --mutation NAME changes one part
(see MUTATIONS); the harness must fail.
"""
import argparse
import os
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADER = ROOT / 'Sources/Windows/TSSavedFrame.h'
DOCUMENT = ROOT / 'Sources/Document/TSDocument.m'
TOOLBAR = ROOT / 'Sources/Windows/TSToolbarController.m'
WIDEST_TOOLBAR = 767  # the default source toolbar in German and Spanish, 6.01

MUTATIONS = {
    'nib-width': (HEADER, 'TSFirstSourceWidth = 780', 'TSFirstSourceWidth = 591'),
    'preview-on-source': (HEADER, 'CGFloat x = MIN(NSMaxX(source), ', 'CGFloat x = MIN(NSMinX(source), '),
    'not-centered': (HEADER, ' + MAX((room - sourceWidth - previewWidth) / 2, 0)', ''),
    'taller-than-screen': (HEADER, 'MAX(NSHeight(visibleFrame) - 2 * TSFirstFrameMargin, 0)', 'NSHeight(visibleFrame)'),
    'given-before-toolbar': (TOOLBAR, '        TSWindowTakeFirstFrame(window);\n', ''),
    'saved-frame-replaced': (DOCUMENT, 'if (! TSHasSavedFrame(DocumentWindowNameKey) && ', 'if ('),
}

PROGRAM = r'''
#import "TSSavedFrame.h"
static int failures = 0;
static void check(BOOL ok, NSString *what) { if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", what.UTF8String); } }
static BOOL inside(NSRect frame, NSRect visible) { return NSContainsRect(visible, frame); }

int main(void) { @autoreleasepool {
    // Visible frames: the menu bar and a Dock at the bottom taken away.
    struct { const char *name; NSRect visible; BOOL sideBySide; } screens[] = {
        {"MacBook Air 13 (1470x956)", {{0, 70}, {1470, 849}}, YES},
        {"MacBook Air 15 (1710x1112)", {{0, 70}, {1710, 1005}}, YES},
        {"MacBook Air 2020 (1440x900)", {{0, 70}, {1440, 805}}, YES},
        {"MacBook 1280x800", {{0, 70}, {1280, 705}}, NO},
        {"Studio Display (2560x1440)", {{0, 0}, {2560, 1415}}, YES},
        {"second screen at the left", {{-1920, 0}, {1920, 1055}}, YES},
    };
    for (size_t i = 0; i < sizeof screens / sizeof screens[0]; i++) {
        NSString *name = @(screens[i].name);
        NSRect v = screens[i].visible, s = TSFirstSourceFrame(v), p = TSFirstPreviewFrame(v);
        check(NSWidth(s) >= WIDEST, [name stringByAppendingFormat:@": source %.0f wide, under the toolbar's %d", NSWidth(s), WIDEST]);
        check(inside(s, v), [name stringByAppendingFormat:@": source %@ off the screen", NSStringFromRect(s)]);
        check(inside(p, v), [name stringByAppendingFormat:@": preview %@ off the screen", NSStringFromRect(p)]);
        check(NSMaxY(s) == NSMaxY(v) - 20 && NSMinY(p) == NSMinY(s) && NSHeight(p) == NSHeight(s),
              [name stringByAppendingString:@": not at the top, side by side"]);
        check(NSWidth(p) >= 600, [name stringByAppendingString:@": preview narrower than 600"]);
        if (screens[i].sideBySide) {
            check(NSMinX(p) == NSMaxX(s), [name stringByAppendingFormat:@": preview %@ not beside the source %@",
                                            NSStringFromRect(p), NSStringFromRect(s)]);
            CGFloat left = NSMinX(s) - NSMinX(v), right = NSMaxX(v) - NSMaxX(p);
            check(fabs(left - right) <= 1, [name stringByAppendingFormat:@": pair not centered (%.0f, %.0f)", left, right]);
        } else
            check(NSMinX(s) == NSMinX(v) + 20 && NSMaxX(p) == NSMaxX(v) - 20,
                  [name stringByAppendingString:@": the preview does not keep to the screen over the source"]);
    }
    // A screen narrower than the source: both keep to it.
    NSRect small = NSMakeRect(0, 0, 700, 500);
    check(inside(TSFirstSourceFrame(small), small) && inside(TSFirstPreviewFrame(small), small), @"small screen: off the screen");
    printf("%s\n", failures ? "FAILED" : "ok");
    return failures ? 1 : 0;
} }
'''.replace('WIDEST', str(WIDEST_TOOLBAR))


def wiring(document, toolbar):
    problems = []
    for key, frame in (('DocumentWindowNameKey', r'TSWindowGiveFirstFrame\(textWindow, TSFirstSourceFrame\(NSScreen\.mainScreen\.visibleFrame\)\);\s*\[textWindow setFrameAutosaveName:DocumentWindowNameKey\];'),
                       ('PdfKitWindowNameKey', r'TSWindowGiveFirstFrame\(self\.pdfKitWindow, TSFirstPreviewFrame\(NSScreen\.mainScreen\.visibleFrame\)\);\s*\[self\.pdfKitWindow setFrameAutosaveName:PdfKitWindowNameKey\];')):
        if not re.search(r'if \(! TSHasSavedFrame\(%s\) && NSScreen\.mainScreen != nil\)\s*' % key + frame, document):
            problems.append('the first frame under %s is not given in setupFromPreferences, only without a saved frame' % key)
    if not re.search(r'TSWindowTakeFirstFrame\(window\);\s*\[window saveFrameUsingName: window\.frameAutosaveName\];', toolbar):
        problems.append('setupToolbar does not give the first frames once the toolbars are there')
    return problems


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mutation', choices=sorted(MUTATIONS))
    args = parser.parse_args()
    texts = {path: path.read_text() for path in (HEADER, DOCUMENT, TOOLBAR)}
    if args.mutation:
        path, old, new = MUTATIONS[args.mutation]
        assert texts[path].count(old) == 1, args.mutation
        texts[path] = texts[path].replace(old, new)
    problems = wiring(texts[DOCUMENT], texts[TOOLBAR])
    with tempfile.TemporaryDirectory(dir=os.environ.get('TMPDIR')) as work:
        work = Path(work)
        (work / 'TSSavedFrame.h').write_text(texts[HEADER])
        (work / 'main.m').write_text(PROGRAM)
        build = subprocess.run(['clang', '-fobjc-arc', '-framework', 'Cocoa', '-I', str(work), str(work / 'main.m'),
                                '-o', str(work / 'frames')], capture_output=True, text=True)
        if build.returncode:
            print(build.stderr)
            return 1
        run = subprocess.run([str(work / 'frames')], capture_output=True, text=True)
        print(run.stdout + run.stderr, end='')
        if run.returncode:
            problems.append('frames')
    for problem in problems:
        print('FAIL:', problem)
    print('PASS' if not problems else 'FAIL')
    return 1 if problems else 0


if __name__ == '__main__':
    raise SystemExit(main())
