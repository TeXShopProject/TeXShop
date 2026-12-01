#!/usr/bin/env python3
"""A TIFF of several pages turns its pages as in the Preview window: toolbar, pinch, Page Up/Down, scrolling, swipes.

The window of an image file uses MyPDFView; the decisions are in TSImagePageNavigation, checked here with a probe,
and the source checks below tie them to the view, the window and the toolbar. Nothing is shown on screen."""
from pathlib import Path
import argparse, re, subprocess, tempfile
from source_tree import include_args

p = argparse.ArgumentParser(); p.add_argument('--mutations', action='store_true'); args = p.parse_args()
r = Path(__file__).resolve().parents[1]
helper = r / 'Sources/Preview/TSImagePageNavigation.m'
read = lambda path: (r / path).read_text(encoding='utf-8', errors='replace')
view, window, toolbar = read('Sources/Preview/MyPDFView.m'), read('Sources/Windows/TSPreviewWindow.m'), read('Sources/Windows/TSToolbarController.m')

def method(text, head):
    start = text.index(head); return text[start:text.index('\n}\n', start)]

# The previous and next page items of the toolbar of an image file are available for a TIFF of several pages.
validate = method(toolbar, '- (BOOL) validateToolbarItem:')
assert validate.count('enable = TSImagePagesTurnable(self.documentType, self.texRep);') == 2 and 'enable = (self.documentType == isPDF);' not in validate
# Page Up and Page Down of the window of an image file go through the view.
assert 'case NSPageUpFunctionKey: [[self.myDocument pdfView] pageUp: self]; return;' in window
assert 'case NSPageDownFunctionKey: [[self.myDocument pdfView] pageDown: self]; return;' in window
up, down = method(view, '- (void)pageUp: (id)sender'), method(view, '- (void)pageDown: (id)sender')
assert '[self top: sender]' in up and '[self showsEndGoingDown: NO]' in up and '[self turnPage: -1]' in up and '[self scrollByScreens: 1]' in up
assert '[self bottom: sender]' in down and '[self showsEndGoingDown: YES]' in down and '[self turnPage: 1]' in down and '[self scrollByScreens: -1]' in down
for m in (up, down): assert '[self showsOnePageAtATime]' in m
assert 'pageStyle == PDF_SINGLE_PAGE_STYLE || pageStyle == PDF_TWO_PAGE_STYLE' in method(view, '- (BOOL)showsOnePageAtATime')
turn = method(view, '- (void)turnPage: (NSInteger)direction')
assert 'TSImageSpreadTarget(current, count, firstPageStyle == PDF_FIRST_RIGHT, direction)' in turn
assert 'shown.origin.y = TSImageEndY(clip.documentRect, shown.size.height, clip.isFlipped, direction > 0);' in turn and '[self scrollClipViewTo: shown.origin];' in turn
# Ends and steps are measured on the screen (the clip view), whatever the rotation and the magnification of the view.
assert 'return TSImageAtEnd(clip.bounds, clip.documentRect, clip.isFlipped, downward);' in method(view, '- (BOOL)showsEndGoingDown: (BOOL)downward')
scroll = method(view, '- (void)scrollByScreens: (NSInteger)screens')
assert 'TSImageScreenStep(clip.bounds.size.height, VERTICAL_SCROLL_OVERLAP)' in scroll and '(screens < 0) == clip.isFlipped ? step : -step' in scroll and 'visibleRect' not in scroll
# Scrolling past a page turns it in Single Page and Two Pages, unless "Do not turn pages by scrolling" is on; the end
# is measured before the scroll, and a turn does not scroll as well.
wheel = method(view, '- (void)scrollWheel: (NSEvent *)theEvent')
assert '![SUD boolForKey: NoScrollPageTurnKey]' in wheel and '[self showsOnePageAtATime]' in wheel
assert '[self showsEndGoingDown: deltaY < 0]' in wheel
assert 'if (step != 0) { [self turnPage: step]; return; }' in wheel and wheel.rstrip().endswith('[super scrollWheel: theEvent];')
swipe = method(view, '- (void)swipeWithEvent: (NSEvent *)theEvent')
assert 'if (theEvent.deltaX < 0) [self turnPage: 1];' in swipe and 'else if (theEvent.deltaX > 0) [self turnPage: -1];' in swipe
assert '[super swipeWithEvent: theEvent];' in swipe
# Pinching sets the magnification and the item of Preview > Magnification, as typing a magnification does.
pinch = method(view, '- (void)magnifyWithEvent: (NSEvent *)theEvent')
assert 'TSImagePinchMagnification(theMagSize, theEvent.magnification)' in pinch and '[self checkMagnificationItemFor: magSize];' in pinch
assert '[self checkMagnificationItemFor: magSize];' in method(view, '- (void) changeScale: sender')
assert "[self.myRep isKindOfClass: [NSPDFImageRep class]]" in method(view, '- (BOOL)showsPages')
project = read('TeXShop.xcodeproj/project.pbxproj')
assert re.search(r'\w+ /\* TSImagePageNavigation\.m in Sources \*/,', project), 'TSImagePageNavigation.m is compiled'

with tempfile.TemporaryDirectory(prefix='texshop-image-page-navigation-') as directory:
    d = Path(directory)
    command = ['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter', '-Wno-deprecated-declarations', '-mmacosx-version-min=14.6',
               *include_args(r), '-framework', 'Cocoa', str(r / 'Tests/ImagePageNavigation.m'), str(helper), '-o', str(d / 'probe')]

    def run(source=None):
        subprocess.run([str(source) if x == str(helper) and source else x for x in command], check=True)
        return subprocess.run([str(d / 'probe')], capture_output=True, text=True, timeout=60)

    result = run(); print(result.stdout.strip(), result.stderr.strip()); assert result.returncode == 0
    if args.mutations:
        text = helper.read_text()
        for name, old, new, failure in [
            ('tiff-ignored', 'documentType == isPDF || (documentType == isTIFF && [rep isKindOfClass:NSPDFImageRep.class])', 'documentType == isPDF || (NO && [rep isKindOfClass:NSPDFImageRep.class])', 'A TIFF of several pages turns pages'),
            ('picture-turns', '(documentType == isTIFF && [rep isKindOfClass:NSPDFImageRep.class])', '(documentType == isTIFF && [rep isKindOfClass:NSObject.class])', 'A TIFF of one page does not turn pages'),
            ('pinch-unclamped', 'MAX(0.2, MIN(current * (1.0 + pinch), PDF_MAX_SCALE / 100.0))', 'current * (1.0 + pinch)', 'Pinching stops at 20%'),
            ('momentum-turns', 'if (momentumPhase != NSEventPhaseNone) return 0;', '', 'The momentum turns none'),
            ('no-latch', 'if (state->turned) return 0;', '', 'One turn for each gesture'),
            ('no-distance', 'if (precise && fabs(state->pending) < TSImageScrollTurnDistance) return 0;', 'if (precise && fabs(state->pending) < 0 * TSImageScrollTurnDistance) return 0;', 'A short scroll past the end turns none'),
            ('turns-inside', 'if (!atEnd) { state->pending = 0; return 0; }', '', 'A notch inside the page turns none'),
            ('reversed', 'return deltaY < 0 ? 1 : -1;', 'return deltaY < 0 ? -1 : 1;', 'Scrolling down past the end turns to the next page'),
            ('wheel-once', 'if (!precise && phase == NSEventPhaseNone) { state->turned = NO; state->pending = 0; }', '', 'Each notch at the end turns a page'),
            ('sideways-turns', 'if (deltaY == 0 || fabs(deltaX) > fabs(deltaY)) return 0;', 'if (deltaY == 0) return 0;', 'Scrolling sideways turns none'),
            ('flip-ignored', 'BOOL largest = downward == flipped;', 'BOOL largest = !downward && flipped;', 'Flipped: the largest y is the bottom'),
            ('step-backward', 'return MAX(height - overlap, height / 2);', 'return height - overlap;', 'A step is never backward'),
            ('land-reversed', 'return top == flipped ? NSMinY(document) : NSMaxY(document) - height;', 'return top ? NSMinY(document) : NSMaxY(document) - height;', 'Unflipped: the top is the largest y'),
            ('spread-alone', 'NSInteger target = direction > 0 ? (first == 0 && firstRight ? 1 : first + 2)', 'NSInteger target = direction > 0 ? (first + 2)', 'The first page alone on the right'),
            ('spread-past-end', 'return (target < 0 || target >= count) ? -1 : target;', 'return target < 0 ? -1 : target;', 'No spread after the last or before the first'),
        ]:
            assert text.count(old) == 1, name
            changed = d / 'TSImagePageNavigation.m'; changed.write_text(text.replace(old, new)); result = run(changed)
            assert result.returncode and 'FAIL: ' + failure in result.stderr, (name, result.stderr)
            print('DETECTED', name)
        assert run().returncode == 0; print('NORMAL CONTROL')
print('image page navigation: OK')
