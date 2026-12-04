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
- with no page to put it on (no pages, or no document), nothing is selected.

--mutation NAME breaks a production line, and the checks must fail:
  no-select (the new annotation is not selected), no-page-check (selected without a page),
  no-reflect (the font panel keeps the old font), edit-while-locked (an annotation is made while
  typesetting may replace the PDF), edit-not-noted (the new annotation does not count as unsaved).
"""
import re, subprocess, sys, tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
s = (root / 'Sources/Preview/MyPDFKitView-Annotations.m').read_text(encoding='utf-8')

def between(start, end):
    a = s.index(start)
    return s[a:s.index(end, a)]

tools = between('- (void)squareAnnotation: (id)sender', '/*\n- (void)popupAnnotation')
select = between('- (void) selectAnnotation: (PDFAnnotation *) annotation', '- (void) annotationChanged')
rect = between('static NSRect RectPlusScale', '\n}\n') + '\n}\n'
reflect = between('- (void) reflectFont', '// ----------------------------------------------------------------------------------------------------------- changeFont')
MUTATIONS = {
    'no-select': ('            [self selectAnnotation: theAnnotation];\n', ''),
    'no-page-check': ('        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked\n',
                      '        if (YES)\n'),
    'edit-while-locked': ('if (! [self annotationEditAllowed])\n', 'if (NO)\n'),
    'edit-not-noted': ('[self noteAnnotationEdit];', ';'),
    'no-reflect': ('            [self selectAnnotation: theAnnotation];\n            [self reflectFont];\n',
                   '            [self selectAnnotation: theAnnotation];\n'),
}
mutation = sys.argv[sys.argv.index('--mutation') + 1] if '--mutation' in sys.argv else None
if mutation:
    old, new = MUTATIONS[mutation]
    assert tools.count(old) == 8, (mutation, tools.count(old))
    tools = tools.replace(old, new)

source = r'''#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#define ARROWMOD 0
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
- (void)selectAnnotation:(PDFAnnotation *)annotation;
- (void)deSelectAll;
@end
@implementation Probe
// Issue #92: no annotation is made while typesetting may replace the PDF; each one made is an edit.
- (BOOL)annotationEditAllowed { return !self.editLocked; }
- (void)noteAnnotationEdit { self.edits++; }
- (BOOL)isArrow:(PDFAnnotation *)a { return [a.type isEqualToString:@"Line"]; }
- (void)specializeArrowAnnotation:(PDFAnnotation *)a {}
- (void)normalizeArrowAnnotation:(PDFAnnotation *)a {}
- (void)delete:(id)sender {}
''' + tools + select + reflect + r'''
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
        ((void (*)(id, SEL, id))objc_msgSend)(view, tool, nil);
        PDFAnnotation *made = page.annotations.lastObject;
        Check(view.edits == edits + 1, [NSString stringWithFormat:@"%@: the new annotation is an unsaved edit", tools[i]]);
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

    if (failures) { printf("%d failures\n", failures); return 1; }
    puts("PASS: the eight one-annotation tools select what they make in edit mode, the font panel follows, nothing without a page or outside edit mode");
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
