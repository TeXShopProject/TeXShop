#!/usr/bin/env python3
"""A new annotation starts out selected (Issue #49), with the production tool methods and nothing on screen.

Builds the production square … popup tools, selectAnnotation: and deSelectAll of
MyPDFKitView-Annotations.m into a PDFView stand-in and checks, for each of the eight tools that
make one annotation:
- in edit mode the new annotation is added to the page shown and is the selected one, so Show Colors,
  Show Fonts and, for Text and Bordered Text, Edit Text act on it at once;
- the annotation selected before is no longer selected;
- the font panel, when it is open, shows the font of a new text annotation (as reflectFont does for a click);
- outside edit mode nothing is added and the selection does not change;
- while typesetting may replace the PDF nothing is added; each annotation made is an unsaved edit (Issue #92);
- with no page to put it on (no pages, or no document), nothing is selected;
- with nothing selected, it goes to the middle of what can be seen, on the page there, inside that page
  (also scrolled to another page, zoomed in near a page corner, on a page turned by 90 degrees, and on a page
  smaller than the annotation, which is then made as small as the page; a note stays inside a 24-point
  page when the PDF is read again).

--mutation NAME breaks a production line, and the checks must fail:
  no-select (the new annotation is not selected), no-page-check (selected without a page),
  no-reflect (the font panel keeps the old font), edit-while-locked (an annotation is made while
  typesetting may replace the PDF), creation-not-noted (the new annotation has no date it was made),
  edit-not-noted (the new annotation does not count as unsaved),
  fixed-place (a fixed place on the page shown), shown-page (the page shown, not the page in the
  middle), not-inside (not kept inside the page), whole-view (the middle of the whole part, under the bars),
  no-shrink (not made smaller on a page smaller than the annotation), small-note (a note smaller than PDFKit
  reads it back, partly off a small page after the PDF is read again).
"""
import re, subprocess, sys, tempfile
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
put = between('static const CGFloat TSNewAnnotationStep', '// The popover wrote a new text')
MUTATIONS = {
    'no-select': ('            [self selectAnnotation: theAnnotation];\n', ''),
    'no-page-check': ('        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked\n',
                      '        if (YES)\n'),
    'edit-while-locked': ('if (! [self annotationEditAllowed])\n', 'if (NO)\n'),
    'creation-not-noted': ('    TSAnnotationNoteCreation(annotation);\n', ''),
    'edit-not-noted': ('    TSAnnotationNoteAddition([self document], annotation, page, order);\n', ''),
    'fixed-place': ('    NSPoint middle = [self convertPoint: [self middleOfSeenArea] toPage: page];\n', '    NSPoint middle = NSMakePoint(250, 250);\n'),
    'shown-page': ('    return page ?: self.currentPage;\n', '    return self.currentPage;\n'),
    'not-inside': ('    origin.x = fmax(NSMinX(box), fmin(origin.x, NSMaxX(box) - size.width));\n    origin.y = fmax(NSMinY(box), fmin(origin.y, NSMaxY(box) - size.height));\n', ''),
    'no-shrink': ('    size.width = fmin(size.width, NSWidth(box));\n    size.height = fmin(size.height, NSHeight(box));\n', ''),
    'small-note': ('        theBounds.size.width = 24.0; theBounds.size.height = 24.0;\n        theBounds = [self boundsForNewAnnotationOfSize:',
                   '        theBounds.size.width = 20.0; theBounds.size.height = 20.0;\n        theBounds = [self boundsForNewAnnotationOfSize:'),
    'whole-view': ('    NSRect seen = NSIntersectionRect(self.bounds, self.safeAreaRect);\n', '    NSRect seen = self.bounds;\n'),
    'gaps-missed': ('                [columns addObject: @(x)];\n', '                ;\n'),
    'rounding-ignored': ('    return fabs(a - b) < distance - 1e-6;\n', '    return fabs(a - b) < distance + 0.01;\n'),
    'rounding-too-wide': ('    return fabs(a - b) < distance - 1e-6;\n', '    return fabs(a - b) < distance - 0.001;\n'),
    'off-the-page-stays': ('        sheet = NSUnionRect(sheet, bounds);', '        ;'),
    'off-the-page-goes': ('    if (NSWidth(sheet) < NSWidth(bounds) || NSHeight(sheet) < NSHeight(bounds))\n', ''),
    'edge-rounding-ignored': ('    area = NSInsetRect(area, -1e-6, -1e-6);', '    '),
    'all-in-the-way': ('return NSPointInRect(other.pointValue, near);', 'return YES;'),
    'too-few-in-the-way': ('NSInsetRect(area, -TSNewAnnotationStep, -TSNewAnnotationStep)', 'area'),
    'out-of-sight': ('{ NSIntersectionRect(sight, sheet), NSIntersectionRect(middle, sheet), sheet }', '{ sheet, sheet, sheet }'),
    'only-in-sight': ('NSIntersectionRect(middle, sheet), sheet }', 'NSIntersectionRect(middle, sheet), NSIntersectionRect(middle, sheet) }'),
    'only-all-in-sight': ('NSIntersectionRect(middle, sheet), sheet }', 'sheet, sheet }'),
    'middle-first': ('{ NSIntersectionRect(sight, sheet), ', '{ NSIntersectionRect(middle, sheet), '),
    'start-outside': ('    bounds.origin.x = fmax(NSMinX(box), fmin(NSMinX(wanted), NSMaxX(box) - NSWidth(wanted)));\n', ''),
    'looked-through-twice': ('i > 0 && NSEqualRects(boxes[i], boxes[i - 1]) ? nil : ', ''),
    'small-step-first': ('others, TSNewAnnotationStep, way)\n', 'others, TSSameCornerDistance, way)\n'),
    'whole-steps-only': ('\n        ?: TSNearestFreeCorner(corner, area, others, TSSameCornerDistance, way)', ''),
    'no-reflect': ('            [self selectAnnotation: theAnnotation];\n            [self reflectFont];\n',
                   '            [self selectAnnotation: theAnnotation];\n'),
}
mutation = sys.argv[sys.argv.index('--mutation') + 1] if '--mutation' in sys.argv else None
if mutation:
    old, new = MUTATIONS[mutation]
    expected = 1 if mutation in ('fixed-place', 'shown-page', 'not-inside', 'whole-view', 'no-shrink', 'small-note') else 8
    if mutation in ('creation-not-noted', 'edit-not-noted', 'gaps-missed', 'rounding-ignored', 'rounding-too-wide', 'off-the-page-stays', 'off-the-page-goes', 'edge-rounding-ignored', 'all-in-the-way', 'too-few-in-the-way', 'out-of-sight', 'only-in-sight', 'only-all-in-sight', 'middle-first', 'start-outside', 'looked-through-twice', 'small-step-first', 'whole-steps-only'):
        assert put.count(old) == 1, (mutation, put.count(old))
        put = put.replace(old, new)
    else:
        assert tools.count(old) == expected, (mutation, tools.count(old))
        tools = tools.replace(old, new)

# How often the page is looked through is counted.
assert put.count('    NSMutableSet<NSNumber *> *columns = ') == 1
put = put.replace('    NSMutableSet<NSNumber *> *columns = ', '    nearestLooks++;\n    NSMutableSet<NSNumber *> *columns = ')

source = r'''#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#import "AnnotationToolMemoryFixture.h"
static NSUInteger added;   // told to the guard as unsaved
static NSUInteger dated;   // given the date they are made, before they are on the page
#define TSAnnotationNoteCreation(annotation) (dated += (annotation).page == nil)
#define TSAnnotationNoteAddition(model, annotation, page, order) (added += [(page).annotations containsObject:(annotation)] && ![(order) containsObject:(annotation)])
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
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
static NSUInteger annotationsRead = NSNotFound;
static NSUInteger nearestLooks = 0;
static void TSAnnotationReadStyledTexts(PDFPage *page) { annotationsRead = page.annotations.count; }
static void TSAnnotationHistoryRecordAdd(id view, PDFAnnotation *annotation, NSUInteger contentBefore) {
    Check(annotationsRead < annotation.page.annotations.count, @"the page is read before the annotation comes");
    annotationsRead = NSNotFound;
}
''' + rect + r'''
@interface Probe : PDFView {
@public
    PDFAnnotation *_activeAnnotation;
    NSRect _wasBounds;
    NSPoint _wasPoint;
    BOOL _editMode;
    NSRect selectedBounds;
    PDFPage *selectedPage;
    BOOL withBorder;
}
@property(strong) Owner *myDocument;
@property(strong) NSWindow *myPDFWindow;
@property BOOL editLocked;
@property NSUInteger edits;
@property CGFloat band;
- (void)selectAnnotation:(PDFAnnotation *)annotation;
- (void)deSelectAll;
@end
@implementation Probe
// A band (title bar, toolbar, annotation bar) over the top of the part, when the test sets one.
- (NSRect)safeAreaRect { NSRect r = self.bounds; r.size.height -= self.band; return r; }
// Issue #92: no annotation is made while typesetting may replace the PDF; each one made is an edit.
- (BOOL)annotationEditAllowed { return !self.editLocked; }
- (void)showAnnotationEdit { self.edits++; }
- (void)drawAnnotationInEveryPartSoon:(PDFAnnotation *)annotation {}
- (TSAnnotationToolMemory *)annotationToolMemory { return [[TSAnnotationToolMemory alloc] initWithDefaults:SUD]; }
- (BOOL)isArrow:(PDFAnnotation *)a { return [a.type isEqualToString:@"Line"]; }
- (void)specializeArrowAnnotation:(PDFAnnotation *)a {}
- (void)normalizeArrowAnnotation:(PDFAnnotation *)a {}
- (void)delete:(id)sender {}
- (BOOL)annotationCanBeSelected:(PDFAnnotation *)a { return ![a.type isEqualToString:@"Popup"]; }
- (void)annotationWillChange {}
- (void)endAnnotationDrag {}
''' + tools + put + select + reflect + r'''
@end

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
    PDFPage *page = [document pageAtIndex:0];
    PDFAnnotation *before = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(10, 10, 20, 20) forType:PDFAnnotationSubtypeSquare withProperties:nil];
    [page addAnnotation:before];
    NSArray *tools = @[@"squareAnnotation:", @"bsquareAnnotation:", @"circleAnnotation:", @"bcircleAnnotation:",
                       @"arrowAnnotation:", @"textAnnotation:", @"btextAnnotation:", @"popupAnnotation:"];
    NSArray *types = @[@"Square", @"Square", @"Circle", @"Circle", @"Line", @"FreeText", @"FreeText", @"Text"];
    for (NSUInteger i = 0; i < tools.count; i++) {
        SEL tool = NSSelectorFromString(tools[i]);
        // Outside edit mode: nothing happens.
        view->_editMode = NO;
        [view selectAnnotation:before];
        NSUInteger count = page.annotations.count;
        ((void (*)(id, SEL, id))objc_msgSend)(view, tool, nil);
        Check(page.annotations.count == count && view->_activeAnnotation == before,
              [NSString stringWithFormat:@"%@ outside edit mode adds nothing and keeps the selection", tools[i]]);
        // In edit mode while typesetting may replace the PDF: nothing is made (Issue #92).
        view->_editMode = YES;
        view.editLocked = YES;
        NSUInteger edits = view.edits;
        ((void (*)(id, SEL, id))objc_msgSend)(view, tool, nil);
        Check(page.annotations.count == count && view.edits == edits && view->_activeAnnotation == before,
              [NSString stringWithFormat:@"%@ while editing is locked adds nothing", tools[i]]);
        view.editLocked = NO;
        // In edit mode: the new annotation is the selected one, and the PDF has an unsaved edit.
        NSUInteger addedBefore = added, datedBefore = dated;
        ((void (*)(id, SEL, id))objc_msgSend)(view, tool, nil);
        PDFAnnotation *made = page.annotations.lastObject;
        Check(dated == datedBefore + 1, [NSString stringWithFormat:@"%@: the new annotation is given the date it is made", tools[i]]);
        Check(added == addedBefore + 1, [NSString stringWithFormat:@"%@: the new annotation is an unsaved edit", tools[i]]);
        Check(view.edits == edits + 1, [NSString stringWithFormat:@"%@: the new annotation is drawn in both parts", tools[i]]);
        Check(page.annotations.count == count + 1 && made != before && [made.type isEqualToString:types[i]],
              [NSString stringWithFormat:@"%@ adds one %@ annotation (%@)", tools[i], types[i], made.type]);
        Check(view->_activeAnnotation == made && view->_activeAnnotation != before,
              [NSString stringWithFormat:@"%@: the new annotation is selected, the one before is not", tools[i]]);
        Check(NSEqualRects(view->_wasBounds, made.bounds),
              [NSString stringWithFormat:@"%@: the selection starts from the bounds of the new annotation", tools[i]]);
    }
    // The font panel follows a new text annotation, as it follows a clicked one.
    NSFontPanel *panel = [NSFontPanel sharedFontPanel];
    [panel setPanelFont:[NSFont fontWithName:@"Times-Roman" size:22] isMultiple:NO];
    view->_editMode = YES;
    [view textAnnotation:nil];
    PDFAnnotation *text = page.annotations.lastObject;
    NSFont *shown = [panel panelConvertFont:[NSFont systemFontOfSize:5]];
    Check(view->_activeAnnotation == text && text.font && fabs(shown.pointSize - text.font.pointSize) < 0.01,
          [NSString stringWithFormat:@"the font panel shows the font of the new text annotation (%.1f, annotation %.1f)", shown.pointSize, text.font.pointSize]);

    // No page to put the annotation on: nothing is selected.
    for (int kind = 0; kind < 2; kind++) {
        Probe *empty = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 600, 800)];
        empty.myDocument = [Owner new];
        if (kind == 0) empty.document = [PDFDocument new];
        empty->_editMode = YES;
        for (NSString *name in tools) {
            ((void (*)(id, SEL, id))objc_msgSend)(empty, NSSelectorFromString(name), nil);
            Check(empty->_activeAnnotation == nil,
                  [NSString stringWithFormat:@"%@ with %@ selects nothing", name, kind == 0 ? @"no pages" : @"no document"]);
        }
    }

    // With nothing selected: the middle of what can be seen, on the page there, inside the page.
    {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 800) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:YES];
        Probe *seen = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 600, 800)];
        window.contentView = seen;
        seen.myDocument = [Owner new];
        PDFDocument *pages = [PDFDocument new];
        for (int i = 0; i < 4; i++) {
            PDFPage *p = [[PDFPage alloc] initWithImage:image];
            if (i == 3) p.rotation = 90;
            [pages insertPage:p atIndex:i];
        }
        seen.document = pages;
        seen.displayMode = kPDFDisplaySinglePageContinuous;
        seen.autoScales = NO;
        seen.scaleFactor = 0.5;
        seen->_editMode = YES;
        seen.band = 100;
        [seen layoutDocumentView];
        for (int pageIndex = 0; pageIndex < 4; pageIndex++) {
            PDFPage *target = [pages pageAtIndex:pageIndex];
            [seen goToPage:target];
            [seen layoutDocumentView];
            NSRect area = seen.safeAreaRect;
            NSPoint middle = NSMakePoint(NSMidX(area), NSMidY(area));
            PDFPage *there = [seen pageForPoint:middle nearest:YES];
            for (NSString *name in tools) {
                [seen deSelectAll];
                [seen clearSelection];
                // Nothing at the place of the new one.
                for (PDFAnnotation *a in there.annotations.copy) [there removeAnnotation:a];
                ((void (*)(id, SEL, id))objc_msgSend)(seen, NSSelectorFromString(name), nil);
                PDFAnnotation *made = there.annotations.lastObject;
                NSPoint centre = [seen convertPoint:middle toPage:there];
                NSRect box = [there boundsForBox:seen.displayBox];
                BOOL onPage = made != nil && made.page == there;
                BOOL inside = onPage && NSContainsRect(box, made.bounds);
                BOOL centred = onPage && fabs(NSMidX(made.bounds) - centre.x) < 0.5 && fabs(NSMidY(made.bounds) - centre.y) < 0.5;
                Check(onPage && inside && centred,
                      [NSString stringWithFormat:@"%@ with nothing selected on page %d goes to the middle of what can be seen (%@ on %@, middle %@)",
                       name, pageIndex + 1, made ? NSStringFromRect(made.bounds) : @"nothing", made.page.label, NSStringFromPoint(centre)]);
            }
        }
        // The same tool again: beside the one there, not on it, each to the right and down on the screen;
        // also on a turned page. A mark of text and a link are not in the way.
        for (int turned = 0; turned < 2; turned++) {
            PDFDocument *one = [PDFDocument new];
            PDFPage *target = [[PDFPage alloc] initWithImage:image];
            target.rotation = turned ? 90 : 0;
            [one insertPage:target atIndex:0];
            seen.document = one; [seen layoutDocumentView];
            for (NSString *name in tools) {
                for (PDFAnnotation *a in target.annotations.copy) [target removeAnnotation:a];
                NSRect last = NSZeroRect;
                for (int i = 0; i < 4; i++) {
                    [seen deSelectAll];
                    ((void (*)(id, SEL, id))objc_msgSend)(seen, NSSelectorFromString(name), nil);
                    PDFAnnotation *made = seen->_activeAnnotation;
                    NSRect now = [seen convertRect:made.bounds fromPage:target];
                    if (i > 0)
                        Check(made.page == target && NSMinX(now) > NSMinX(last) + 1 && NSMidY(now) < NSMidY(last) - 1,
                              [NSString stringWithFormat:@"%@ number %d on a page turned by %ld is to the right of and below the one before (%@, %@)", name, i + 1, (long)target.rotation, NSStringFromRect(now), NSStringFromRect(last)]);
                    last = now;
                }
            }
            for (PDFAnnotation *a in target.annotations.copy) [target removeAnnotation:a];
            [seen deSelectAll]; [seen squareAnnotation:nil];
            NSRect place = seen->_activeAnnotation.bounds;
            [target removeAnnotation:seen->_activeAnnotation];
            for (PDFAnnotationSubtype type in @[PDFAnnotationSubtypeHighlight, PDFAnnotationSubtypeLink])
                [target addAnnotation:[[PDFAnnotation alloc] initWithBounds:place forType:type withProperties:nil]];
            [seen deSelectAll]; [seen squareAnnotation:nil];
            Check(NSEqualRects(seen->_activeAnnotation.bounds, place), @"a mark of text and a link do not push a new annotation aside");
            // The same words marked again: one mark. In another way: two.
            NSUInteger marks = target.annotations.count;
            PDFAnnotation *mark = [[PDFAnnotation alloc] initWithBounds:place forType:PDFAnnotationSubtypeHighlight withProperties:nil];
            [seen putNewAnnotation:mark onPage:target withoutPopup:YES];
            Check(target.annotations.count == marks, @"the same words highlighted twice have one mark");
            mark = [[PDFAnnotation alloc] initWithBounds:place forType:PDFAnnotationSubtypeUnderline withProperties:nil];
            [seen putNewAnnotation:mark onPage:target withoutPopup:YES];
            Check(target.annotations.count == marks + 1, @"highlighted words can be underlined");
        }
        // Pages with room in one direction only, or with little room.
        for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(100, 500)], [NSValue valueWithSize:NSMakeSize(500, 100)],
                                [NSValue valueWithSize:NSMakeSize(110, 110)]]) {
            PDFDocument *strip = [PDFDocument new];
            PDFPage *narrow = [[PDFPage alloc] initWithImage:[NSImage imageWithSize:size.sizeValue flipped:NO drawingHandler:^BOOL(NSRect r) { NSRectFill(r); return YES; }]];
            [strip insertPage:narrow atIndex:0];
            seen.document = strip; [seen layoutDocumentView];
            NSMutableSet<NSString *> *places = [NSMutableSet set];
            int count = size.sizeValue.width == size.sizeValue.height ? 4 : 6;
            for (int i = 0; i < count; i++) {
                [seen deSelectAll]; [seen squareAnnotation:nil];
                NSRect made = seen->_activeAnnotation.bounds;
                Check(NSContainsRect(NSInsetRect([narrow boundsForBox:seen.displayBox], -0.5, -0.5), made), @"on a narrow page a new annotation stays on the page");
                [places addObject:NSStringFromPoint(made.origin)];
            }
            Check(places.count == count, [NSString stringWithFormat:@"%d squares on a page of %@ are at %lu places", count, NSStringFromSize(size.sizeValue), (unsigned long)places.count]);
        }
        // Every free place counts: gaps between annotations already there, up to the edges of the page, against a search point by point.
        srandom(123);
        for (int round = 0; round < 60; round++) {
            CGFloat width = 100 + random() % 60, height = 100 + random() % 25;
            PDFDocument *full = [PDFDocument new];
            PDFPage *tight = [[PDFPage alloc] initWithImage:[NSImage imageWithSize:NSMakeSize(width, height) flipped:NO drawingHandler:^BOOL(NSRect r) { NSRectFill(r); return YES; }]];
            [full insertPage:tight atIndex:0];
            seen.document = full; [seen layoutDocumentView];
            NSRect tightBox = [tight boundsForBox:seen.displayBox], wanted = NSMakeRect(NSMinX(tightBox) + (width - 100) / 2, NSMinY(tightBox) + (height - 100) / 2, 100, 100);
            for (int i = 0; i < 40; i++) {
                BOOL room = NO;
                for (CGFloat x = 0; x <= width - 100 && !room; x += 0.25)
                    for (CGFloat y = 0; y <= height - 100 && !room; y += 0.25) {
                        BOOL clear = YES;
                        for (PDFAnnotation *o in tight.annotations)
                            if (fabs(NSMinX(o.bounds) - NSMinX(tightBox) - x) < 4.02 && fabs(NSMinY(o.bounds) - NSMinY(tightBox) - y) < 4.02) { clear = NO; break; }
                        room = clear;
                    }
                NSRect place = [seen boundsClearOfAnnotations:wanted onPage:tight];
                BOOL taken = NO;
                for (PDFAnnotation *o in tight.annotations)
                    if (fabs(NSMinX(o.bounds) - NSMinX(place)) < 3.99 && fabs(NSMinY(o.bounds) - NSMinY(place)) < 3.99) taken = YES;
                Check(NSContainsRect(NSInsetRect(tightBox, -0.001, -0.001), place), @"a new annotation stays on a page with little room");
                Check(!(taken && room), [NSString stringWithFormat:@"a free place on a page of %gx%g with %d annotations is used", width, height, i]);
                if (!room) break;
                // Every other one is put anywhere, as in a PDF from elsewhere.
                if (i % 2) place.origin = NSMakePoint(NSMinX(tightBox) + (random() % 1000) / 1000.0 * (width - 100), NSMinY(tightBox) + (random() % 1000) / 1000.0 * (height - 100));
                [tight addAnnotation:[[PDFAnnotation alloc] initWithBounds:place forType:PDFAnnotationSubtypeSquare withProperties:nil]];
            }
        }
        // Room of just the distance is used, and a whole step where there is room for one. (width, wanted x)
        for (NSValue *strip in @[[NSValue valueWithPoint:NSMakePoint(104.0078, 4.0078)], [NSValue valueWithPoint:NSMakePoint(104, 4)], [NSValue valueWithPoint:NSMakePoint(104.0005, 4.0005)],
                                 [NSValue valueWithPoint:NSMakePoint(112.0078, 12)], [NSValue valueWithPoint:NSMakePoint(112, 12)], [NSValue valueWithPoint:NSMakePoint(125, 12)]]) {
            PDFDocument *stripDocument = [PDFDocument new];
            PDFPage *low = [PDFPage new];
            NSRect lowBox = NSMakeRect(0, 0, strip.pointValue.x, 100);
            [low setBounds:lowBox forBox:kPDFDisplayBoxMediaBox]; [low setBounds:lowBox forBox:kPDFDisplayBoxCropBox];
            [stripDocument insertPage:low atIndex:0];
            // The annotation there may be a hair off the wanted place.
            CGFloat hair = strip.pointValue.x == 104.0005 ? 0.0005 : 0;
            [low addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(hair, 0, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
            NSRect aside = [seen boundsClearOfAnnotations:NSMakeRect(0, 0, 100, 100) onPage:low];
            Check(fabs(NSMinX(aside) - strip.pointValue.y) < 0.02 && NSMinY(aside) == 0 && NSMaxX(aside) <= NSMaxX(lowBox) + 1e-6,
                  [NSString stringWithFormat:@"on a page %g wide the new annotation goes to %g (%@)", strip.pointValue.x, strip.pointValue.y, NSStringFromRect(aside)]);
        }
        // Partly off the page, as next to text selected near its edge: the next ones are off the ones already there, and on the page.
        for (NSValue *off in @[[NSValue valueWithPoint:NSMakePoint(200, 760)], [NSValue valueWithPoint:NSMakePoint(200, -40)], [NSValue valueWithPoint:NSMakePoint(-30, 300)],
                               [NSValue valueWithPoint:NSMakePoint(560, 300)], [NSValue valueWithPoint:NSMakePoint(560, 760)], [NSValue valueWithPoint:NSMakePoint(-30, -40)]])
            for (NSNumber *turn in @[@0, @90, @180, @270]) {
                PDFDocument *edgeDocument = [PDFDocument new];
                PDFPage *edge = [PDFPage new];
                NSRect sheet = NSMakeRect(0, 0, 600, 800), asked = {off.pointValue, {100, 100}};
                [edge setBounds:sheet forBox:kPDFDisplayBoxMediaBox]; [edge setBounds:sheet forBox:kPDFDisplayBoxCropBox];
                edge.rotation = turn.integerValue;
                [edgeDocument insertPage:edge atIndex:0];
                seen.document = edgeDocument; [seen layoutDocumentView];
                for (int i = 0; i < 12; i++) {
                    NSRect place = [seen boundsClearOfAnnotations:asked onPage:edge];
                    BOOL taken = NO;
                    for (PDFAnnotation *o in edge.annotations)
                        if (fabs(NSMinX(o.bounds) - NSMinX(place)) < 3.99 && fabs(NSMinY(o.bounds) - NSMinY(place)) < 3.99) taken = YES;
                    Check(!taken && (i > 0 ? NSContainsRect(NSInsetRect(sheet, -0.001, -0.001), place) : NSEqualRects(place, asked)),
                          [NSString stringWithFormat:@"annotation %d asked for at %@, page turned by %@, goes to %@", i, NSStringFromRect(asked), turn, NSStringFromRect(place)]);
                    [edge addAnnotation:[[PDFAnnotation alloc] initWithBounds:place forType:PDFAnnotationSubtypeSquare withProperties:nil]];
                }
            }
        // A low page whose edges are no round numbers: there is room beside the first one.
        PDFDocument *lowDocument = [PDFDocument new];
        PDFPage *lowPage = [PDFPage new];
        [lowPage setBounds:NSMakeRect(50, 4.82, 600, 40) forBox:kPDFDisplayBoxMediaBox]; [lowPage setBounds:NSMakeRect(50, 4.82, 600, 40) forBox:kPDFDisplayBoxCropBox];
        [lowDocument insertPage:lowPage atIndex:0];
        [lowPage addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(250, 5.468, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
        NSRect beside = [seen boundsClearOfAnnotations:NSMakeRect(250, 5.468, 100, 100) onPage:lowPage];
        Check(fabs(NSMinX(beside) - 262) < 0.01 && fabs(NSMinY(beside) - 5.468) < 0.01, [NSString stringWithFormat:@"on a low page the new annotation goes beside the first one (%@)", NSStringFromRect(beside)]);
        // So it is whatever the edges of the page and the place are.
        srandom(1230);
        for (int i = 0; i < 300; i++) {
            NSRect lowBox = NSMakeRect((random() % 100000) / 997.0, (random() % 100000) / 997.0, 600, 20 + (random() % 60000) / 997.0);
            PDFDocument *anyDocument = [PDFDocument new];
            PDFPage *any = [PDFPage new];
            [any setBounds:lowBox forBox:kPDFDisplayBoxMediaBox]; [any setBounds:lowBox forBox:kPDFDisplayBoxCropBox];
            [anyDocument insertPage:any atIndex:0];
            seen.document = anyDocument; [seen layoutDocumentView];
            NSRect first = NSMakeRect(NSMinX(lowBox) + 200, NSMinY(lowBox) + (random() % 10000) / 997.0, 100, 100);
            [any addAnnotation:[[PDFAnnotation alloc] initWithBounds:first forType:PDFAnnotationSubtypeSquare withProperties:nil]];
            NSRect second = [seen boundsClearOfAnnotations:first onPage:any];
            Check(fabs(NSMinX(second) - NSMinX(first)) > 3.99 || fabs(NSMinY(second) - NSMinY(first)) > 3.99, [NSString stringWithFormat:@"the second annotation at %@ on the page %@ goes beside the first one", NSStringFromRect(first), NSStringFromRect(lowBox)]);
        }
        seen.document = lowDocument; [seen layoutDocumentView];
        // One whose corner is above the page is in the way all the same.
        PDFAnnotation *higher = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(262, 10.468, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil];
        [lowPage addAnnotation:higher];
        beside = [seen boundsClearOfAnnotations:NSMakeRect(250, 5.468, 100, 100) onPage:lowPage];
        Check(fabs(NSMinX(beside) - 238) < 0.01 && fabs(NSMinY(beside) - 5.468) < 0.01, [NSString stringWithFormat:@"the new annotation keeps off one above the page (%@)", NSStringFromRect(beside)]);
        [lowPage removeAnnotation:higher];
        // Thousands of annotations there do not take long, where the whole width has to be looked through.
        for (int i = 0; i < 4000; i++)
            [lowPage addAnnotation:[[PDFAnnotation alloc] initWithBounds:i % 40 ? NSMakeRect(50 + i / 8.0, 5 + i % 25, 10, 10) : NSMakeRect(50 + i / 8.0, 5.468, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
        NSTimeInterval lowBegan = NSProcessInfo.processInfo.systemUptime;
        beside = [seen boundsClearOfAnnotations:NSMakeRect(250, 5.468, 100, 100) onPage:lowPage];
        NSTimeInterval lowTook = NSProcessInfo.processInfo.systemUptime - lowBegan;
        Check(lowTook < 0.3, [NSString stringWithFormat:@"4001 annotations on a low page: %@ after %.3f s", NSStringFromRect(beside), lowTook]);
        // Zoomed in, next to an edge of what can be seen and partly off the page: a new annotation stays in sight, and is off the others also once there is no room left in sight.
        for (NSNumber *turn in @[@0, @90, @180, @270])
            for (int side = 0; side < 4; side++) {
                PDFDocument *nearDocument = [PDFDocument new];
                PDFPage *nearPage = [PDFPage new];
                NSRect sheet = NSMakeRect(50, 100, 600, 800);
                [nearPage setBounds:sheet forBox:kPDFDisplayBoxMediaBox]; [nearPage setBounds:sheet forBox:kPDFDisplayBoxCropBox];
                nearPage.rotation = turn.integerValue;
                [nearDocument insertPage:nearPage atIndex:0];
                seen.document = nearDocument; seen.scaleFactor = 4; [seen layoutDocumentView];
                BOOL right = side & 1, above = side & 2;
                [seen goToRect:NSMakeRect(345, above ? 898 : 100, 2, 2) onPage:nearPage]; [seen layoutDocumentView];
                NSRect sight = [seen convertRect:seen.bounds toPage:nearPage];
                NSRect asked = NSMakeRect(right ? NSMaxX(sight) - 9 : NSMinX(sight) - 91, above ? 860 : 40, 100, 100);
                Check(NSIntersectsRect(sight, asked) && NSMinX(sight) > 50 && NSMaxX(sight) < 650, [NSString stringWithFormat:@"a part of the page is in sight (%@)", NSStringFromRect(sight)]);
                NSUInteger hidden = 0, same = 0;
                for (int i = 0; i < 15; i++) {
                    NSRect place = [seen boundsClearOfAnnotations:asked onPage:nearPage];
                    for (PDFAnnotation *o in nearPage.annotations)
                        if (fabs(NSMinX(o.bounds) - NSMinX(place)) < 3.99 && fabs(NSMinY(o.bounds) - NSMinY(place)) < 3.99) { same++; break; }
                    if (i < 10 && !NSIntersectsRect(sight, place)) hidden++;
                    [nearPage addAnnotation:[[PDFAnnotation alloc] initWithBounds:place forType:PDFAnnotationSubtypeSquare withProperties:nil]];
                    if (i == 10)  // all the places in sight are taken
                        for (CGFloat x = NSMinX(sight) - 100; x <= NSMaxX(sight); x += 7)
                            for (CGFloat y = NSMinY(sight) - 100; y <= NSMaxY(sight) + 100; y += 7)
                                [nearPage addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(x, y, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
                }
                Check(hidden == 0 && same == 0, [NSString stringWithFormat:@"zoomed in at %@, page turned by %@: %lu of 10 out of sight, %lu on another one", NSStringFromRect(asked), turn, (unsigned long)hidden, (unsigned long)same]);
            }
        // Zoomed in so far that an annotation is larger than what can be seen below the toolbar: the next ones are still seen.
        {
            PDFDocument *farDocument = [PDFDocument new];
            PDFPage *farPage = [PDFPage new];
            NSRect sheet = NSMakeRect(50, 100, 600, 800);
            [farPage setBounds:sheet forBox:kPDFDisplayBoxMediaBox]; [farPage setBounds:sheet forBox:kPDFDisplayBoxCropBox];
            [farDocument insertPage:farPage atIndex:0];
            CGFloat bandBefore = seen.band;
            seen.document = farDocument; seen.band = 100; seen.scaleFactor = 8; [seen layoutDocumentView];
            [seen goToRect:NSMakeRect(350, 500, 2, 2) onPage:farPage]; [seen layoutDocumentView];
            [seen clearSelection];
            for (int i = 0; i < 16; i++) {
                [seen deSelectAll]; [seen squareAnnotation:nil];
                NSRect made = farPage.annotations.lastObject.bounds, sight = [seen convertRect:seen.safeAreaRect toPage:farPage];
                Check(NSWidth(sight) < 100 && NSHeight(sight) < 100 && NSPointInRect(NSMakePoint(NSMidX(made), NSMidY(made)), NSInsetRect(sight, -0.01, -0.01)),
                      [NSString stringWithFormat:@"square %d zoomed in far has its middle in sight (%@ in %@)", i, NSStringFromRect(made), NSStringFromRect(sight)]);
                for (PDFAnnotation *o in farPage.annotations)
                    if (o != farPage.annotations.lastObject && fabs(NSMinX(o.bounds) - NSMinX(made)) < 3.99 && fabs(NSMinY(o.bounds) - NSMinY(made)) < 3.99)
                        Check(NO, [NSString stringWithFormat:@"square %d zoomed in far lies on another one", i]);
            }
            // On a small page the next one goes to a free place on the page before one partly off it.
            {
                PDFDocument *stripDocument = [PDFDocument new];
                PDFPage *strip = [PDFPage new];
                NSRect paper = NSMakeRect(0, 0, 100, 200);
                [strip setBounds:paper forBox:kPDFDisplayBoxMediaBox]; [strip setBounds:paper forBox:kPDFDisplayBoxCropBox];
                [stripDocument insertPage:strip atIndex:0];
                seen.document = stripDocument; seen.scaleFactor = 8; [seen layoutDocumentView];
                [seen goToRect:NSMakeRect(10, 190, 2, 2) onPage:strip]; [seen layoutDocumentView];
                for (int y = 52; y <= 100; y += 6)
                    [strip addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(0, y, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
                NSRect asked = NSMakeRect(15, 167.046, 100, 100);
                [strip addAnnotation:[[PDFAnnotation alloc] initWithBounds:asked forType:PDFAnnotationSubtypeSquare withProperties:nil]];
                NSRect place = [seen boundsClearOfAnnotations:asked onPage:strip];
                Check(NSContainsRect(NSInsetRect(paper, -0.001, -0.001), place) && NSMinY(place) < 48.01, [NSString stringWithFormat:@"on a small page with room left the next one is on the page (%@)", NSStringFromRect(place)]);
                seen.document = farDocument; [seen layoutDocumentView];
            }
            // At a place at the edge of what can be seen: all of it in sight where it fits, else its middle.
            for (NSNumber *zoom in @[@4, @8])
                for (int side = 0; side < 4; side++) {
                    for (PDFAnnotation *o in [farPage.annotations copy]) [farPage removeAnnotation:o];
                    seen.scaleFactor = zoom.doubleValue; [seen layoutDocumentView];
                    [seen goToRect:NSMakeRect(350, 500, 2, 2) onPage:farPage]; [seen layoutDocumentView];
                    NSRect sight = [seen convertRect:seen.safeAreaRect toPage:farPage];
                    NSRect asked = NSMakeRect(side & 1 ? NSMaxX(sight) - 9 : NSMinX(sight) - 91, side & 2 ? NSMaxY(sight) - 60 : NSMinY(sight) - 40, 100, 100);
                    NSMutableSet *spots = [NSMutableSet set];
                    for (int i = 0; i < 8; i++) {
                        NSRect place = [seen boundsClearOfAnnotations:asked onPage:farPage];
                        BOOL good = i == 0 ? NSEqualRects(place, asked)
                            : zoom.intValue == 4 ? NSContainsRect(NSInsetRect(sight, -0.01, -0.01), place)
                            : NSPointInRect(NSMakePoint(NSMidX(place), NSMidY(place)), NSInsetRect(sight, -0.01, -0.01));
                        Check(good, [NSString stringWithFormat:@"annotation %d at the edge %d of what can be seen, zoomed in %@ times, goes to %@ in %@", i, side, zoom, NSStringFromRect(place), NSStringFromRect(sight)]);
                        [spots addObject:NSStringFromPoint(place.origin)];
                        [farPage addAnnotation:[[PDFAnnotation alloc] initWithBounds:place forType:PDFAnnotationSubtypeSquare withProperties:nil]];
                    }
                    Check(spots.count == 8, @"each one at the edge of what can be seen has its own place");
                }
            seen.band = bandBefore;
        }
        seen.scaleFactor = 1;
        // A full page that is all in sight is looked through only once.
        {
            PDFDocument *fullDocument = [PDFDocument new];
            PDFPage *fullPage = [PDFPage new];
            NSRect sheet = NSMakeRect(50, 100, 500, 550);
            [fullPage setBounds:sheet forBox:kPDFDisplayBoxMediaBox]; [fullPage setBounds:sheet forBox:kPDFDisplayBoxCropBox];
            [fullDocument insertPage:fullPage atIndex:0];
            seen.document = fullDocument; [seen layoutDocumentView];
            for (int c = 0; c < 55; c++)
                for (int r = 0; r <= 60; r++)
                    [fullPage addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(50 + 7.5 * c, 100 + 7.5 * r, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
            nearestLooks = 0;
            NSRect asked = NSMakeRect(250, 325, 100, 100), stays = [seen boundsClearOfAnnotations:asked onPage:fullPage];
            Check(NSEqualRects(stays, asked) && nearestLooks == 2, [NSString stringWithFormat:@"a full page is looked through once for each distance (%lu, %@)", (unsigned long)nearestLooks, NSStringFromRect(stays)]);
        }
        // The same as it is done: words selected near the top of a page, and the same tool used again and again.
        NSMutableData *written = [NSMutableData data];
        CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)written);
        CGRect paper = CGRectMake(0, 0, 600, 800);
        CGContextRef context = CGPDFContextCreate(consumer, &paper, NULL);
        CGPDFContextBeginPage(context, NULL);
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
        [@"Words near the top" drawAtPoint:NSMakePoint(80, 750) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14]}];
        NSGraphicsContext.currentContext = nil;
        CGPDFContextEndPage(context); CGPDFContextClose(context); CGContextRelease(context); CGDataConsumerRelease(consumer);
        PDFDocument *topDocument = [[PDFDocument alloc] initWithData:written];
        PDFPage *top = [topDocument pageAtIndex:0];
        seen.document = topDocument; [seen layoutDocumentView];
        for (NSString *name in @[@"squareAnnotation:", @"circleAnnotation:", @"arrowAnnotation:"]) {
            for (PDFAnnotation *o in [top.annotations copy]) [top removeAnnotation:o];
            NSMutableSet *spots = [NSMutableSet set];
            for (int i = 0; i < 5; i++) {
                PDFSelection *words = [topDocument findString:@"near" withOptions:0].firstObject;
                Check(words != nil && NSMinY([words boundsForPage:top]) > 700, @"the words near the top are found");
                [seen deSelectAll];
                [seen setCurrentSelection:words];
                ((void (*)(id, SEL, id))objc_msgSend)(seen, NSSelectorFromString(name), nil);
                [spots addObject:NSStringFromPoint(top.annotations.lastObject.bounds.origin)];
            }
            Check(spots.count == 5, [NSString stringWithFormat:@"%@ five times at words near the top of the page makes them at %lu places", name, (unsigned long)spots.count]);
        }
        [seen clearSelection];
        // A hair less than the distance is not enough.
        PDFDocument *hairDocument = [PDFDocument new];
        PDFPage *hairPage = [PDFPage new];
        [hairPage setBounds:NSMakeRect(0, 0, 112, 100) forBox:kPDFDisplayBoxMediaBox]; [hairPage setBounds:NSMakeRect(0, 0, 112, 100) forBox:kPDFDisplayBoxCropBox];
        [hairDocument insertPage:hairPage atIndex:0];
        [hairPage addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(0.0005, 0, 100, 100) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
        NSRect hairPlace = [seen boundsClearOfAnnotations:NSMakeRect(4, 0, 100, 100) onPage:hairPage];
        Check(fabs(NSMinX(hairPlace) - 4.0005) < 1e-4, [NSString stringWithFormat:@"3.9995 points beside another is the same place (%.5f)", NSMinX(hairPlace)]);
        // A tall page with hundreds of annotations on it does not take long.
        PDFDocument *tallDocument = [PDFDocument new];
        PDFPage *tall = [PDFPage new];
        [tall setBounds:NSMakeRect(0, 0, 100, 10000) forBox:kPDFDisplayBoxMediaBox]; [tall setBounds:NSMakeRect(0, 0, 100, 10000) forBox:kPDFDisplayBoxCropBox];
        [tallDocument insertPage:tall atIndex:0];
        for (int i = 0; i <= 800; i++)
            [tall addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(0, 2590 + 6 * i, 10, 10) forType:PDFAnnotationSubtypeSquare withProperties:nil]];
        NSTimeInterval began = NSProcessInfo.processInfo.systemUptime;
        NSRect tallPlace = [seen boundsClearOfAnnotations:NSMakeRect(0, 4900, 100, 100) onPage:tall];
        NSTimeInterval took = NSProcessInfo.processInfo.systemUptime - began;
        Check(took < 0.5 && (NSMaxY(tallPlace) < 2597 || NSMaxY(tallPlace) > 7403), [NSString stringWithFormat:@"801 annotations down a tall page: %@ after %.3f s", NSStringFromRect(tallPlace), took]);
        seen.document = pages; [seen layoutDocumentView];
        // Zoomed in near the top left corner of the first page: the middle is near the edge; the annotation stays inside.
        seen.scaleFactor = 8;
        PDFPage *first = [pages pageAtIndex:0];
        NSRect firstBox = [first boundsForBox:seen.displayBox];
        [seen goToRect:NSMakeRect(NSMinX(firstBox), NSMaxY(firstBox) - 2, 2, 2) onPage:first];
        [seen layoutDocumentView];
        for (NSString *name in tools) {
            [seen deSelectAll];
            ((void (*)(id, SEL, id))objc_msgSend)(seen, NSSelectorFromString(name), nil);
            PDFAnnotation *made = first.annotations.lastObject;
            Check(made.page == first && NSContainsRect(firstBox, made.bounds),
                  [NSString stringWithFormat:@"%@ zoomed in near a corner keeps the new annotation inside the page (%@)", name, NSStringFromRect(made.bounds)]);
        }
        // A page smaller than the annotation (a cropped figure, 60 by 40 points): the annotation is made as small as the page.
        PDFDocument *small = [PDFDocument new];
        PDFPage *tiny = [[PDFPage alloc] initWithImage:image];
        [tiny setBounds:NSMakeRect(80, 110, 60, 40) forBox:kPDFDisplayBoxCropBox];
        [small insertPage:tiny atIndex:0];
        seen.document = small;
        seen.displayBox = kPDFDisplayBoxCropBox;
        seen.scaleFactor = 1;
        [seen layoutDocumentView];
        NSRect tinyBox = [tiny boundsForBox:kPDFDisplayBoxCropBox];
        for (NSString *name in tools) {
            [seen deSelectAll];
            ((void (*)(id, SEL, id))objc_msgSend)(seen, NSSelectorFromString(name), nil);
            PDFAnnotation *made = tiny.annotations.lastObject;
            Check(made.page == tiny && NSContainsRect(tinyBox, made.bounds) && NSWidth(made.bounds) > 0 && NSHeight(made.bounds) > 0,
                  [NSString stringWithFormat:@"%@ on a page smaller than the annotation keeps it inside the page (%@ in %@)", name,
                   made ? NSStringFromRect(made.bounds) : @"nothing", NSStringFromRect(tinyBox)]);
        }
        // A note on a page just large enough for it (24 by 24 points) is still inside the page when the
        // saved PDF is read again, which gives a note 24 by 24 points.
        PDFDocument *square = [PDFDocument new];
        PDFPage *least = [[PDFPage alloc] initWithImage:image];
        [least setBounds:NSMakeRect(80, 110, 24, 24) forBox:kPDFDisplayBoxCropBox];
        [square insertPage:least atIndex:0];
        seen.document = square;
        [seen layoutDocumentView];
        [seen deSelectAll];
        ((void (*)(id, SEL, id))objc_msgSend)(seen, NSSelectorFromString(@"popupAnnotation:"), nil);
        least.annotations.lastObject.contents = @"note";
        PDFDocument *again = [[PDFDocument alloc] initWithData:[square dataRepresentation]];
        PDFPage *readPage = [again pageAtIndex:0];
        PDFAnnotation *read = nil;
        for (PDFAnnotation *a in readPage.annotations)
            if ([a.type isEqualToString:@"Text"]) read = a;
        Check(read != nil && NSContainsRect([readPage boundsForBox:kPDFDisplayBoxCropBox], read.bounds),
              [NSString stringWithFormat:@"a note on a 24-point page is inside the page when the PDF is read again (%@)",
               read ? NSStringFromRect(read.bounds) : @"nothing"]);
    }

    if (failures) { printf("%d failures\n", failures); return 1; }
    puts("PASS: the eight one-annotation tools select what they make in edit mode, the font panel follows, nothing without a page or outside edit mode, and with nothing selected they place it in the middle of what can be seen");
} return 0; }
'''
with tempfile.TemporaryDirectory(prefix='texshop-annotation-select-') as tmp:
    p = Path(tmp)
    (p / 'main.m').write_text(source, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-fobjc-arc', '-Wno-unused-variable', '-Wno-objc-method-access',
                    '-framework', 'Cocoa', '-framework', 'Quartz', str(p / 'main.m'), '-o', str(p / 'probe')], check=True)
    rc = subprocess.run([str(p / 'probe')], timeout=30, env={'TMPDIR': tmp, 'HOME': tmp, 'PATH': '/usr/bin:/bin'}).returncode
    if mutation:
        print(f'mutation {mutation}: ' + ('detected' if rc else 'NOT detected'))
        sys.exit(0 if rc else 1)
    sys.exit(rc)
