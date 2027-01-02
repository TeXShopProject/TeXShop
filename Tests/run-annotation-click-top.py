#!/usr/bin/env python3
"""A click selects the annotation that is seen (Issue #92), with the production code and nothing on screen.

Builds the production Text and Bordered Text tools, annotationMouseDown:, selectAnnotation: and
specialPointInRect: of MyPDFKitView-Annotations.m into a PDFView stand-in and checks:
- of two text annotations in the same spot (new ones are put beside each other), a click there selects the
  one made last, which is drawn on top and seen, not the one hidden under it, so Edit Text shows
  and changes the text seen;
- a click on a part of the lower annotation that the upper one does not cover still selects the lower one;
- a click outside both selects nothing; outside edit mode a click selects nothing;
- on a page as Preview writes a note on a rectangle (rectangle, note, then the note's Popup annotation
  last, which PDFKit draws only when open): with the popup closed, a click on the rectangle where the
  popup lies selects the rectangle and a drag from there moves it, a click where only the popup lies
  selects nothing, and Tab goes from the rectangle to the note and back; with the popup open, those
  clicks select the popup and Tab reaches it; a click on the note selects the note; Tab with nothing
  else that can be seen keeps the selection;
- a click on an annotation takes the keyboard from a text field, as from the search field in the drawer,
  and keeps the annotation selected; a click that selects nothing goes on to the rest of mouseDown:;
  when leaving the field zooms the page, the annotation stays selected and the drag ends;
- a new text annotation says at first what Preview's new text box says, in each of the 12 languages
  (Preview 11.0 on macOS 27.2, Localizable.loctable, key FreeTextAnnotationDefaultContents).

--mutation NAME breaks a production line, and the checks must fail:
  bottom-first (annotations are tried from the bottom, as up to 6.00),
  test-text (a new text annotation says a fixed English text, as up to 6.00),
  popup-clicked (a click may select a closed Popup annotation, as in 6.00 RC6),
  tab-to-popup (Tab may go to a closed Popup annotation),
  open-popup-passed (an open Popup annotation, which PDFKit draws, is passed over too),
  keyboard-stays (a click on an annotation leaves the keyboard where it was, as up to 6.01),
  drag-after-zoom (the drag goes on when leaving the field zoomed the page),
  tab-without-seen (Tab with nothing else that can be seen selects one that cannot).
"""
import subprocess, sys, tempfile
from mutation_outcome import broken, not_made, require_failed_check
from pathlib import Path

root = Path(__file__).resolve().parents[1]
s = (root / 'Sources/Preview/MyPDFKitView-Annotations.m').read_text(encoding='utf-8')

def between(start, end):
    a = s.index(start)
    return s[a:s.index(end, a)]

tools = between('// A new annotation with nothing selected goes to the middle', '/*\n- (void)popupAnnotation')
select = between('- (void) selectAnnotation: (PDFAnnotation *) annotation', '- (void) annotationChanged')
rect = between('static NSRect RectPlusScale', '\n}\n') + '\n}\n'
reflect = between('- (void) reflectFont', '// ----------------------------------------------------------------------------------------------------------- changeFont')
inside = between('- (BOOL) specialPointInRect: (NSPoint)point : (NSRect)bounds', '- (void) setEditMode: (id)sender')
put = between('static const CGFloat TSNewAnnotationStep', '// The popover wrote a new text')
seen = between('// PDFKit does not draw a closed Popup annotation', '- (BOOL) isTextLine')
tab = between('// Tab key was hit; move focus to the next widget.', '- (void) delete: (id) sender')
click = between('- (BOOL)annotationMouseDown: (NSEvent *)theEvent', '// -------------------------------------------------------------------------------------------------------- mouseDragged')

# The start of mouseDown:, up to where a click that selected no annotation goes on.
view_source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
start = view_source.index('- (void) mouseDownKeepingPinnedLinkPreview: (NSEvent *) theEvent\n')
press = view_source[start:view_source.index('    if (drawMark) {', start)] + '    passedOn = YES;\n}\n'

MUTATIONS = {
    'drag-after-zoom': ('            [self endAnnotationDrag];\n        return;\n', '            ;\n        return;\n'),
    'keyboard-stays': ('        [[self window] makeFirstResponder: self];\n', ''),
    'bottom-first': ('    for (i = numAnnotations - 1; newActiveAnnotation == NULL && i >= 0; i--)\n', '    for (i = 0; newActiveAnnotation == NULL && i < numAnnotations; i++)\n'),
    'popup-clicked': ('        if (! [self annotationCanBeSelected: [annotations objectAtIndex: i]])\n            continue;\n', ''),
    'tab-to-popup': ('            if ([self annotationCanBeSelected: [annotations objectAtIndex: index]])\n', '            if (YES)\n'),
    'open-popup-passed': ('(! [theAnnotation.type isEqualToString: @"Popup"] || theAnnotation.isOpen)', '! [theAnnotation.type isEqualToString: @"Popup"]'),
    'tab-without-seen': ('        if (newActiveAnnotation != nil)\n            [self selectAnnotation: newActiveAnnotation];', '        [self selectAnnotation: newActiveAnnotation ?: [annotations objectAtIndex: index]];'),
    'test-text': ('    return NSLocalizedString(@"Text of a new text annotation", ', '    return @"Strange, world"; (void)NSLocalizedString(@"Text of a new text annotation", '),
}
mutation = sys.argv[sys.argv.index('--mutation') + 1] if '--mutation' in sys.argv else None
if mutation:
    old, new = MUTATIONS[mutation]
    if (click + tools + tab + seen + press).count(old) != 1:
        not_made(mutation, 'its text is not in exactly one place')
    click = click.replace(old, new)
    tools = tools.replace(old, new)
    tab = tab.replace(old, new)
    seen = seen.replace(old, new)
    press = press.replace(old, new)

# Preview's first text of a new text box, per language of TeXShop (Preview 11.0, macOS 27.2).
PREVIEW = {'en': 'Text', 'de': 'Text', 'es': 'Texto', 'fr': 'Texte', 'it': 'Testo', 'ja': 'テキスト', 'ko': '텍스트',
           'nl': 'Tekst', 'pt': 'Texto', 'pt-PT': 'Texto', 'ro': 'Text', 'zh_CN': '文本'}
strings_failures = []
for language, word in PREVIEW.items():
    path = root / f'Resources/Interfaces/{language}.lproj/Localizable.strings'
    text = path.read_text(encoding='utf-8')
    line = f'"Text of a new text annotation" = "{word}";'
    if text.count(line) != 1 or text.count('"Text of a new text annotation"') != 1:
        strings_failures.append(f'{language}: no single line {line}')
languages = sorted(p.parent.name[:-6] for p in (root / 'Resources/Interfaces').glob('*.lproj/Localizable.strings'))
if sorted(PREVIEW) != languages:
    strings_failures.append(f'the languages with Localizable.strings are {languages}')
for f in strings_failures:
    print('FAIL:', f)

source = r'''#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TestAppKitIsolation.h"
#import "AnnotationToolMemoryFixture.h"
#import "TSAnnotationList.h"
#define TSAnnotationNoteAddition(...)
#define TSAnnotationNoteCreation(...)
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static BOOL TSAnnotationEditingAllowed(PDFDocument *document) { return YES; }
@interface Owner : NSObject
- (BOOL)useFullSplitWindow;
- (NSWindow *)fullSplitWindow;
@end
@implementation Owner
- (BOOL)useFullSplitWindow { return NO; }
- (NSWindow *)fullSplitWindow { return nil; }
@end
// The undo history is checked in run-annotation-undo.py; here it records nothing.
@interface TSAnnotationLook : NSObject
+ (instancetype)lookOfAnnotation:(PDFAnnotation *)annotation;
@end
@implementation TSAnnotationLook
+ (instancetype)lookOfAnnotation:(PDFAnnotation *)annotation { return [self new]; }
@end
static NSUInteger TSAnnotationContent(PDFDocument *document) { return 0; }
static void TSAnnotationHistoryRecordAdd(id view, PDFAnnotation *annotation, NSUInteger contentBefore) {}
static void TSAnnotationReadStyledTexts(PDFPage *page) {}
// No popover is open here.
@interface TSAnnotationTextPopover : NSObject
+ (void)finishPendingOutsideClicks;
@end
@implementation TSAnnotationTextPopover
+ (void)finishPendingOutsideClicks {}
@end
''' + rect + r'''
@interface Probe : PDFView <NSTextFieldDelegate> {
@public
    PDFAnnotation *_activeAnnotation;
    NSRect _wasBounds;
    NSPoint _wasPoint;
    BOOL _editMode;
    NSRect selectedBounds;
    PDFPage *selectedPage;
    BOOL withBorder;
    NSPoint _mouseDownLoc;
    NSPoint _clickDelta;
    BOOL _mouseDownInAnnotation;
    BOOL _resizing;
    BOOL _resizeLineUsingStart;
    TSAnnotationLook *_dragLook;
    NSUInteger _dragContent;
    PDFAnnotation *_dragAnnotation;
    NSUInteger _dragEditContent;
    BOOL passedOn;
    BOOL zoomOnLeaving;
    PDFAnnotation *_pressedNote;
}
@property(strong) Owner *myDocument;
@property(strong) NSWindow *myPDFWindow;
- (void)selectAnnotation:(PDFAnnotation *)annotation;
- (void)deSelectAll;
- (void)advanceFocus;
@end
@implementation Probe
- (NSRect)safeAreaRect { return self.bounds; }
- (BOOL)annotationEditAllowed { return YES; }
// Notes opened by a click are checked in run-annotation-notes.py.
- (BOOL)noteMouseDown:(NSEvent *)event { return NO; }
- (TSAnnotationToolMemory *)annotationToolMemory { return [[TSAnnotationToolMemory alloc] initWithDefaults:SUD]; }
- (void)noteAnnotationEdit {}
- (void)showAnnotationEdit {}
- (void)drawAnnotationInEveryPartSoon:(PDFAnnotation *)annotation {}
- (BOOL)marksSeveralLines:(PDFAnnotation *)a { return NO; }
- (BOOL)isArrow:(PDFAnnotation *)a { return [a.type isEqualToString:@"Line"]; }
- (BOOL)isPopup:(PDFAnnotation *)a { return [a.type isEqualToString:@"Text"]; }
- (BOOL)selectedArrowHasEndAtPoint:(NSPoint)point isStart:(BOOL *)isStart { return NO; }
- (NSRect)resizeThumbForRect:(NSRect)rect rotation:(int)rotation { return NSZeroRect; }
- (void)specializeArrowAnnotation:(PDFAnnotation *)a {}
- (void)normalizeArrowAnnotation:(PDFAnnotation *)a {}
- (void)delete:(id)sender {}
- (void)annotationWillChange {}
- (void)endAnnotationDrag { _dragLook = nil; }
// The magnification field applies its number when it loses the keyboard.
- (void)controlTextDidEndEditing:(NSNotification *)note { if (zoomOnLeaving) { self.autoScales = NO; self.scaleFactor = 2 * self.scaleFactor; } }
''' + seen + tools + put + select + reflect + inside + click + press + tab + r'''
@end

// How much is drawn inside a rectangle of the page, as -[MyPDFKitView drawPage:] draws it.
static NSUInteger Ink(PDFPage *page, NSRect area)
{
    NSRect box = [page boundsForBox:kPDFDisplayBoxMediaBox];
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)box.size.width pixelsHigh:(NSInteger)box.size.height
                                bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:context];
    [page drawWithBox:kPDFDisplayBoxMediaBox toContext:context.CGContext];
    [NSGraphicsContext restoreGraphicsState];
    NSUInteger n = 0;
    for (NSInteger y = (NSInteger)NSMinY(area); y < (NSInteger)NSMaxY(area); y++)
        for (NSInteger x = (NSInteger)NSMinX(area); x < (NSInteger)NSMaxX(area); x++) {
            NSUInteger pixel[4];
            [bitmap getPixel:pixel atX:x - (NSInteger)NSMinX(box) y:(NSInteger)NSMaxY(box) - 1 - y];
            if (MIN(pixel[0], MIN(pixel[1], pixel[2])) < 245) n++;   // not the white page
        }
    return n;
}

// An annotation that says it is on a page whose annotations do not list it.
@interface Stray : PDFAnnotation
@property(weak) PDFPage *onPage;
@end
@implementation Stray
- (PDFPage *)page { return self.onPage; }
@end

static PDFAnnotation *Click(Probe *view, PDFPage *page, NSPoint pagePoint)
{
    NSPoint point = [view convertPoint:pagePoint fromPage:page];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0 timestamp:0
                                    windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1];
    [view annotationMouseDown:event];
    return view->_activeAnnotation;
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    Probe *view = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 600, 800)];
    view.myDocument = [Owner new];
    PDFDocument *document = [PDFDocument new];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
    [image lockFocus]; [NSColor.whiteColor set]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [image unlockFocus];
    [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
    view.document = document;
    [view layoutDocumentView];
    PDFPage *page = [document pageAtIndex:0];
    view->_editMode = YES;

    // Text, then Bordered Text, moved so that the second covers the first in the same spot.
    [view textAnnotation:nil];
    PDFAnnotation *under = page.annotations.lastObject;
    [view btextAnnotation:nil];
    PDFAnnotation *over = page.annotations.lastObject;
    // Both say what Preview's new text box says (NSLocalizedString gives the key without the app's bundle).
    Check(under != over && [under.contents isEqual:@"Text of a new text annotation"] && [over.contents isEqual:@"Text of a new text annotation"],
          [NSString stringWithFormat:@"Text and Bordered Text make two text annotations with the localized first text (%@, %@)", under.contents, over.contents]);
    Check(under.color.alphaComponent == 0 && over.color.alphaComponent > 0, @"the lower one is the plain text, the upper one has a background");
    Check(!NSEqualRects(under.bounds, over.bounds), @"the second new annotation is beside the first, not on it");
    over.bounds = under.bounds;
    [view deSelectAll];
    NSPoint middle = NSMakePoint(NSMidX(over.bounds), NSMidY(over.bounds));
    PDFAnnotation *picked = Click(view, page, middle);
    Check(picked == over, [NSString stringWithFormat:@"a click selects the annotation seen on top (%@)", picked == under ? @"the hidden one" : @"another"]);

    // The lower one where nothing covers it.
    NSRect lower = under.bounds; lower.origin.y -= 40; lower.size.height += 40; under.bounds = lower;
    [view deSelectAll];
    picked = Click(view, page, NSMakePoint(NSMidX(lower), NSMinY(lower) + 5));
    Check(picked == under, @"a click on the uncovered part of the lower annotation selects it");
    [view deSelectAll];
    picked = Click(view, page, middle);
    Check(picked == over, @"where both lie, the upper one is still selected");

    [view deSelectAll];
    picked = Click(view, page, NSMakePoint(20, 20));
    Check(picked == nil, @"a click outside both selects nothing");
    view->_editMode = NO;
    picked = Click(view, page, middle);
    Check(picked == nil, @"outside edit mode a click selects nothing");

    // A note on a rectangle, as Preview writes it: the rectangle, the note in it, and the note's
    // Popup annotation last, lying partly over the rectangle.
    view->_editMode = YES;
    for (PDFAnnotation *each in [page.annotations copy]) [page removeAnnotation:each];
    PDFAnnotation *square = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(250, 500, 120, 80) forType:PDFAnnotationSubtypeSquare withProperties:nil];
    [page addAnnotation:square];
    PDFAnnotation *note = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(300, 540, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
    note.contents = @"MEMO";
    [page addAnnotation:note];
    PDFAnnotation *popup = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(330, 420, 180, 120) forType:PDFAnnotationSubtypePopup withProperties:nil];
    note.popup = popup;   // PDFKit puts the popup on the page, after the note
    for (PDFAnnotation *each in [page.annotations copy])   // the one PDFKit made with the note
        if ([each.type isEqualToString:@"Popup"] && each != popup)
            [page removeAnnotation:each];
    if ([page.annotations indexOfObjectIdenticalTo:popup] == NSNotFound)
        [page addAnnotation:popup];
    Check(page.annotations.count == 3 && page.annotations.lastObject == popup, [NSString stringWithFormat:@"the popup is last on the page (%@)", [page.annotations valueForKey:@"type"]]);
    // PDFKit draws the popup only when it is open.
    popup.open = NO;
    NSUInteger closedInk = Ink(page, popup.bounds);
    popup.open = YES;
    NSUInteger openInk = Ink(page, popup.bounds);
    Check(openInk > closedInk + 1000, [NSString stringWithFormat:@"PDFKit draws the open popup and not the closed one (ink %lu, %lu)", (unsigned long)openInk, (unsigned long)closedInk]);
    for (int open = 0; open <= 1; open++) {
        popup.open = open;
        NSString *state = open ? @"open" : @"closed";
        PDFAnnotation *seen = open ? popup : square;
        [view deSelectAll];
        picked = Click(view, page, NSMakePoint(355, 510));
        Check(picked == seen, [NSString stringWithFormat:@"a click on the rectangle where the %@ popup lies selects the %@ (%@)", state, open ? @"popup" : @"rectangle", picked.type]);
        Check(view->_mouseDownInAnnotation && view->_dragAnnotation == seen,
              [NSString stringWithFormat:@"a drag from there moves what is seen (%@ popup)", state]);
        [view deSelectAll];
        picked = Click(view, page, NSMakePoint(312, 552));
        Check(picked == note, [NSString stringWithFormat:@"a click on the note selects the note (%@ popup, %@)", state, picked.type]);
        [view deSelectAll];
        picked = Click(view, page, NSMakePoint(450, 450));
        Check(picked == (open ? popup : nil), [NSString stringWithFormat:@"a click where only the %@ popup lies selects %@ (%@)", state, open ? @"it" : @"nothing", picked.type]);
        // Tab: rectangle, note, (the open popup,) rectangle again.
        [view selectAnnotation:square];
        [view advanceFocus];
        Check(view->_activeAnnotation == note, [NSString stringWithFormat:@"Tab goes from the rectangle to the note (%@ popup, %@)", state, view->_activeAnnotation.type]);
        [view advanceFocus];
        if (open) {
            Check(view->_activeAnnotation == popup, [NSString stringWithFormat:@"Tab goes from the note to the open popup (%@)", view->_activeAnnotation.type]);
            [view advanceFocus];
        }
        Check(view->_activeAnnotation == square, [NSString stringWithFormat:@"Tab comes back to the rectangle (%@ popup, %@)", state, view->_activeAnnotation.type]);
    }
    // The search field in the drawer has the keyboard, and the annotation is clicked.
    popup.open = NO;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 840) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    [window.contentView addSubview:view];
    NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 805, 200, 24)];
    [window.contentView addSubview:field];
    for (int hit = 1; hit >= 0; hit--) {
        [view deSelectAll];
        [window makeFirstResponder:field];
        Check(field.currentEditor != nil && window.firstResponder == field.currentEditor, @"the search field has the keyboard before the click");
        view->passedOn = NO;
        NSPoint point = [view convertPoint:hit ? NSMakePoint(260, 570) : NSMakePoint(20, 20) fromPage:page];
        [view mouseDownKeepingPinnedLinkPreview:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:[view convertPoint:point toView:nil] modifierFlags:0
            timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1]];
        if (hit) {
            Check(window.firstResponder == view, [NSString stringWithFormat:@"a click on an annotation takes the keyboard (%@)", window.firstResponder.className]);
            Check(view->_activeAnnotation == square && view->_mouseDownInAnnotation && view->_dragLook != nil && view->_dragAnnotation == square && !view->passedOn, @"the annotation clicked stays selected and can be dragged");
        }
        else
            Check(view->_activeAnnotation == nil && view->passedOn, @"a click that selects nothing goes on");
    }
    // The same with a number typed in the magnification field and not applied yet.
    [view deSelectAll];
    field.delegate = view;
    [window makeFirstResponder:field];
    view->zoomOnLeaving = YES;
    CGFloat scale = view.scaleFactor;
    [view mouseDownKeepingPinnedLinkPreview:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
        location:[view convertPoint:[view convertPoint:NSMakePoint(260, 570) fromPage:page] toView:nil] modifierFlags:0
        timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1]];
    Check(view.scaleFactor > 1.5 * scale, @"leaving the field zooms the page");
    Check(window.firstResponder == view && view->_activeAnnotation == square, @"the annotation clicked stays selected when the page is zoomed");
    Check(view->_mouseDownInAnnotation && view->_dragLook == nil, @"the drag ends when the page is zoomed under the pointer");
    view->zoomOnLeaving = NO;
    field.delegate = nil;
    view.scaleFactor = scale;
    [view removeFromSuperview];
    // With nothing else that can be seen, Tab keeps the selection.
    popup.open = NO;
    square.shouldDisplay = NO;
    [view selectAnnotation:note];
    [view advanceFocus];
    Check(view->_activeAnnotation == note, [NSString stringWithFormat:@"Tab with only hidden annotations besides the note stays on it (%@)", view->_activeAnnotation.type]);
    // The same when the selected one is no longer among the page's annotations.
    Stray *stray = [[Stray alloc] initWithBounds:NSMakeRect(10, 10, 20, 20) forType:PDFAnnotationSubtypeSquare withProperties:nil];
    stray.onPage = page;
    note.shouldDisplay = NO;
    view->_activeAnnotation = stray;
    [view advanceFocus];
    Check(view->_activeAnnotation == stray, [NSString stringWithFormat:@"Tab with nothing on the page that can be seen keeps the selection (%@)", view->_activeAnnotation.type]);
    note.shouldDisplay = YES;
    square.shouldDisplay = YES;
    // A page with only the rectangle: Tab stays on it.
    [page removeAnnotation:popup]; [page removeAnnotation:note];
    [view selectAnnotation:square];
    [view advanceFocus];
    Check(view->_activeAnnotation == square, @"Tab with one annotation stays on it");

    if (failures) { printf("%d failures\n", failures); return 1; }
    puts("PASS: a click selects the annotation seen on top, the lower one where it is not covered, nothing outside them or outside edit mode; a note's closed Popup annotation is neither clicked nor reached with Tab, an open one is; a click on an annotation takes the keyboard; a new text annotation says what Preview says");
} return 0; }
'''
with tempfile.TemporaryDirectory(prefix='texshop-annotation-click-') as tmp:
    p = Path(tmp)
    (p / 'main.m').write_text(source, encoding='utf-8')
    build = subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-I', str(root / 'Sources/Preview'), '-fobjc-arc', '-Wno-unused-variable', '-Wno-objc-method-access',
                            '-framework', 'Cocoa', '-framework', 'Quartz', str(p / 'main.m'), '-o', str(p / 'probe')],
                           capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-2000:])
    result = subprocess.run([str(p / 'probe')], timeout=30, capture_output=True, text=True,
                            env={'TMPDIR': tmp, 'HOME': tmp, 'CFFIXED_USER_HOME': tmp, 'PATH': '/usr/bin:/bin'})
    print(result.stdout, end='')
    if mutation:
        if not require_failed_check(mutation, result) and not strings_failures:
            sys.exit(f'FAIL: mutation {mutation} was not detected')
        print(f'PASS: detected mutation {mutation}')
        sys.exit(0)
    if result.returncode or strings_failures:
        print(result.stderr[-3000:], end='')
        sys.exit(1)
