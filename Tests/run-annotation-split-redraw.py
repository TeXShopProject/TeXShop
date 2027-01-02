#!/usr/bin/env python3
"""Every part of a split Preview draws an annotation as it is now (Issue #92), with the production code
and nothing on screen.

PDFKit draws a change to an annotation (its text, place, size) in only one of the views that show its
PDF; the other part keeps drawing it as it was (seen on macOS 15, 26 and 27). TeXShop puts the changed
annotation, and those drawn over it, on the page again, which every view draws anew.

Builds annotationMouseDown:, annotationMouseDragged:, annotationMouseUp:, noteAnnotationEdit,
annotationAppearanceChanged:, the Text and Bordered Text tools of MyPDFKitView-Annotations.m and the
production TSAnnotationTextPopover into two PDFView stand-ins in a window that is never shown, and
checks, in the top part, in the bottom part, and with the Preview not split:
- a new annotation is put on its page once, which every part draws;
- a text typed in the popover goes into the annotation; split, it is put on the page again;
- a drag moves the annotation; split, nothing is put again while the mouse moves, and it is put on
  the page again once when the mouse goes up;
- not split (the second part has no PDF, or shows it but is in no window), nothing is put again;
- the annotations drawn over the changed one are put again with it, in the same order, and the
  selection stays;
- split, the other part is drawn again too, so its own mark of a selected annotation follows it;
- a note (Text) keeps its page as it was: the popup TeXShop takes off a new note does not come back
  when the note, or one under it, is put again, and a note read with its popup on the page (right
  after it, after another annotation, or before it) keeps it there once, in its place, after a drag
  and Remove Image Streams;
- Remove Image Streams with nothing selected puts the page's annotations again when split;
- before macOS 27, where only the view that laid a page out last draws its changes (Issue #123), each
  part in turn lays its pages out and has what changed put on the page again, and what was taken off put
  there and off once more, so that both draw the annotations as they are; soon after the change, once for
  changes that follow each other closely and now and then while they go on, the part in use last; a drag
  begins with both parts, and no earlier change is drawn in the middle of it; a change followed by the end
  of the split is drawn, one followed by another PDF is not; the place of the page stays; not split, and on
  macOS 27, no page is laid out.

--mutation NAME breaks a production line, and the checks must fail:
  no-redraw (nothing is put on the page again), redraw-unsplit (put again also when not split),
  redraw-while-dragging (put again on every move of a drag), no-redraw-after-drag (not put again
  when the drag ends), popover-no-redraw (the popover does not ask for it), only-the-one (only the
  changed annotation is put again, and it comes on top of those drawn over it), no-mark-redraw (a
  part that has the annotation selected keeps its mark where the annotation was), popup-comes-back
  (the popup of a new note comes back on the page), popup-not-in-place (a popup the page had stays
  where PDFKit puts it), only-from-the-changed-one (a popup below the changed annotation, taken off
  with its note, is not put back), streams-one-part (Remove Image Streams is drawn in one part only), and the older- ones and newer-laid-out
  (the pages before macOS 27).
"""
import subprocess, sys, tempfile
from mutation_outcome import broken, not_made, require_failed_check, replace_counted
from pathlib import Path
from source_tree import source_file

root = Path(__file__).resolve().parents[1]
s = (root / 'Sources/Preview/MyPDFKitView-Annotations.m').read_text(encoding='utf-8')
popover = source_file(root, 'TSAnnotationTextPopover.m').read_text(encoding='utf-8')
history = source_file(root, 'TSAnnotationHistory.m').read_text(encoding='utf-8')

# The loop that takes off what is not in its place on the page.
ARRANGE = ("        if (kept == now.count)\n            break;\n        for (NSUInteger i = kept; i < now.count; i++) {\n"
           "            // A note's popup is taken off first: taken off with the note, an open one is still saved.\n"
           "            PDFAnnotation *popup = now[i].popup;\n            if (popup != nil && [now indexOfObjectIdenticalTo:popup] != NSNotFound)\n"
           "                [page removeAnnotation:popup];\n            [page removeAnnotation:now[i]];\n        }\n")

MUTATIONS = {
    'no-redraw': ('s', '    TSAnnotationPutOnPageAgain(annotation);\n    [self drawAnnotationInEveryPartSoon', '    [self drawAnnotationInEveryPartSoon'),
    'redraw-unsplit': ('s', '        || [first window] == nil || [second window] == nil)\n        return;\n',
                       '        || NO)\n        { if (first == nil) return; }\n'),
    'redraw-while-dragging': ('s', '    if (_activeAnnotation && ! _dragging)\n', '    if (_activeAnnotation)\n'),
    'no-redraw-after-drag': ('s', '    if (_dragEditContent != _dragContent)\n        [self annotationAppearanceChanged: moved];\n', ''),
    'popover-no-redraw': ('popover', '            [(id<TSAnnotationSelecting>)view annotationAppearanceChanged:annotation];', '            ;'),
    'popup-comes-back': ('history', '            for (NSUInteger j = at + 1; j < added.count; j++)\n                [page removeAnnotation:added[j]];', '            ;'),
    'popup-not-in-place': ('history', '            for (NSUInteger j = at + 1; j < added.count; j++)\n                [page removeAnnotation:added[j]];',
                           '            for (NSUInteger j = at + 1; j < added.count; j++)\n                if ([order indexOfObjectIdenticalTo:added[j]] == NSNotFound) [page removeAnnotation:added[j]];'),
    'only-the-one': ('history', ARRANGE, '        break;\n'),
    'only-from-the-changed-one': ('history', ARRANGE, ARRANGE + '        break;\n'),
    'streams-one-part': ('s', '          [self annotationAppearanceChanged: [annotations firstObject]];\n', ''),
    'older-not-laid-out': ('s', '    [self drawAnnotationInEveryPartSoon: annotation];\n    // A part', '    // A part'),
    'older-new-not-seen': ('s', '    [self showAnnotationEdit];\n    [self drawAnnotationInEveryPartSoon: annotation];\n', '    [self showAnnotationEdit];\n'),
    'older-undo-not-seen': ('s', '    [self drawAnnotationInEveryPartSoon: annotation];\n    if (popup', '    if (popup'),
    'older-not-put-again': ('s', '            TSAnnotationsDrawAnew([pages objectForKey: page] ?: @[], page);\n', '            ;\n'),
    'older-put-again-once': ('s', '        for (PDFPage *page in pages)\n            TSAnnotationsDrawAnew([pages objectForKey: page] ?: @[], page);\n    }\n',
                             '    }\n    for (PDFPage *page in pages)\n        TSAnnotationsDrawAnew([pages objectForKey: page] ?: @[], page);\n'),
    'older-gone-stays': ('history', '    if (gone.count) {\n', '    if (NO) {\n'),
    'older-lowest-only-last': ('history', 'lowest = MIN(lowest, at);', 'lowest = lowest == NSNotFound ? at : MAX(lowest, at);'),
    'older-only-the-last-change': ('s', '            [changed setObject: [part->_annotationsToDraw objectForKey: annotation] forKey: annotation];\n', '            ;\n'),
    'older-late-change-lost': ('s', '                    [part->_annotationsToDraw setObject: page forKey: annotation];\n', '                    ;\n'),
    'older-late-only-the-first': ('s', '                for (PDFAnnotation *annotation in annotations)\n                    [part->_annotationsToDraw setObject: page forKey: annotation];\n',
                                  '                [part->_annotationsToDraw setObject: page forKey: annotations.firstObject];\n'),
    'older-streams-of-the-first': ('s', '          [self drawAnnotationsInEveryPartSoon: annotations];\n', ''),
    'older-drag-not-seen': ('s', 'if (dragStarts && _mouseDownInAnnotation && [self onePartDrawsChanges])', 'if (NO)'),
    'older-every-move': ('s', 'if (dragStarts && _mouseDownInAnnotation', 'if (_mouseDownInAnnotation'),
    'older-part-in-use-first': ('s', 'in [[self annotationParts] reverseObjectEnumerator])', 'in [self annotationParts])'),
    'older-each-change': ('s', '        [NSObject cancelPreviousPerformRequestsWithTarget: part selector: @selector(drawChangedAnnotations) object: nil];\n', '        ;\n'),
    'older-drawn-in-the-drag': ('s', '[self drawAnnotations: [self takeAnnotationsToDraw] inEveryPartShowing: [self document]];', '[self drawAnnotations: nil inEveryPartShowing: [self document]];'),
    'older-never-while-changing': ('s', '            if (now - askedAt > 0.25)\n', '            if (NO)\n'),
    'older-other-pdf-drawn': ('s', '    if (document != nil)\n        [self drawAnnotations: changed inEveryPartShowing: document];', '    [self drawAnnotations: changed inEveryPartShowing: [self document]];'),
    'older-lost-with-the-second-part': ('s', '    if (document != nil)\n', '    if (document != nil && [self document] == document)\n'),
    'older-lost-with-the-split': ('s', '    if (document != nil)\n', '    if (document != nil && [self onePartDrawsChanges])\n'),
    'older-place-lost': ('s', '        [scroll.contentView scrollToPoint: place];\n', ''),
    'older-only-in-default-mode': ('s', 'inModes: @[NSRunLoopCommonModes]', 'inModes: @[NSDefaultRunLoopMode]'),
    'newer-laid-out': ('s', '        return NO;\n    PDFDocument *document = [self document];', '        ;\n    PDFDocument *document = [self document];'),
    'no-mark-redraw': ('s', '    [first setNeedsDisplay: YES];\n    [second setNeedsDisplay: YES];\n', ''),
}
mutation = sys.argv[sys.argv.index('--mutation') + 1] if '--mutation' in sys.argv else None
if mutation:
    where, old, new = MUTATIONS[mutation]
    if where == 's':
        s = replace_counted(s, old, new, mutation)
    elif where == 'history':
        history = replace_counted(history, old, new, mutation)
    else:
        popover = replace_counted(popover, old, new, mutation)

# The test says which system it runs on.
SYSTEM = '    if (@available(macOS 27.0, *))\n'
if s.count(SYSTEM) != 1:
    broken('the check of the system was not found once')
s = s.replace(SYSTEM, '    if (Newer)\n')

def between(start, end):
    a = s.index(start)
    return s[a:s.index(end, a)]

tools = between('// A new annotation with nothing selected goes to the middle', '/*\n- (void)popupAnnotation')
select = between('- (void) selectAnnotation: (PDFAnnotation *) annotation', '- (void) annotationChanged')
rect = between('static NSRect RectPlusScale', '\n}\n') + '\n}\n'
reflect = between('- (void) reflectFont', '// ----------------------------------------------------------------------------------------------------------- changeFont')
inside = between('- (BOOL) specialPointInRect: (NSPoint)point : (NSRect)bounds', '- (void) setEditMode: (id)sender')
seen = between('// PDFKit does not draw a closed Popup annotation', '- (BOOL) isTextLine')
down = between('- (BOOL)annotationMouseDown: (NSEvent *)theEvent', '// -------------------------------------------------------------------------------------------------------- mouseDragged')
drag = between('- (BOOL) annotationMouseDragged: (NSEvent *)theEvent', '// ------------------------------------------------------------------------------------------------------------- mouseUp')
up = between('- (BOOL) annotationMouseUp: (NSEvent *)theEvent', '// ------------------------------------------------------------------------------------------------------------- keyDown')
note = between('- (void) noteAnnotationEdit', '\n@end')
streams = between('- (void) removeStreams', '\n}\n') + '\n}\n'

source = r'''#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationHistory.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationTextPopover.h"
#import "AnnotationToolMemoryFixture.h"
#import "TSAnnotationList.h"
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }

// What is taken off and put on pages, in order.
static NSMutableArray<NSString *> *Log;
static IMP originalAdd, originalRemove;
// As PDFKit does before macOS 27: what each part (the first, the second) has drawn of the annotations. A change
// of a page reaches only the part that laid it out last.
static NSMutableArray<NSString *> *LaidOut;   // the parts that laid their pages out, in order
static int Drawing;
static NSMutableDictionary<NSValue *, NSString *> *Drawn[2];
static NSValue *Key(PDFAnnotation *a) { return [NSValue valueWithNonretainedObject:a]; }
static NSString *Look(PDFAnnotation *a) { return [NSString stringWithFormat:@"%@ %@ %@", a.userName, NSStringFromRect(a.bounds), a.color]; }
static void LoggedAdd(PDFPage *self, SEL _cmd, PDFAnnotation *a) { Drawn[Drawing][Key(a)] = Look(a); [Log addObject:[@"+" stringByAppendingString:a.userName ?: @"?"]]; ((void (*)(id, SEL, id))originalAdd)(self, _cmd, a); }
static void LoggedRemove(PDFPage *self, SEL _cmd, PDFAnnotation *a) { Drawn[Drawing][Key(a)] = nil; [Log addObject:[@"-" stringByAppendingString:a.userName ?: @"?"]]; ((void (*)(id, SEL, id))originalRemove)(self, _cmd, a); }

@interface Owner : NSObject
@property(strong) PDFView *myPDFKitView;
@property(strong) PDFView *myPDFKitView2;
- (BOOL)useFullSplitWindow;
- (NSWindow *)fullSplitWindow;
@end
@implementation Owner
- (BOOL)useFullSplitWindow { return NO; }
- (NSWindow *)fullSplitWindow { return nil; }
- (void)annotationWillBeRemoved:(PDFAnnotation *)annotation {}
- (void)closeAnnotationNote {}
- (void)editAnnotationText:(id)sender {}
@end
static BOOL Newer = YES;
// The parts that laid their pages out anew, in order.
static void TSContentWidthNoteAnnotationChange(PDFDocument *document) {}
void TSAnnotationNoteCreation(PDFAnnotation *annotation) {}
#define MyPDFKitView Probe
''' + rect + r'''
@interface Probe : PDFView <TSAnnotationSelecting, TSAnnotationHistoryView> {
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
    BOOL _dragging;
    NSMapTable<PDFAnnotation *, PDFPage *> *_annotationsToDraw;
    __weak PDFDocument *_documentToDraw;
    NSTimeInterval _drawingAskedAt;
    BOOL _resizing;
    BOOL _resizeLineUsingEnd;
    BOOL _resizeLineUsingStart;
    TSAnnotationLook *_dragLook;
    NSUInteger _dragContent;
    PDFAnnotation *_dragAnnotation;
    NSUInteger _dragEditContent;
    PDFAnnotation *_pressedNote;
    BOOL _pressedOnIcon;
}
@property(strong) Owner *myDocument;
@property(strong) NSWindow *myPDFWindow;
@property NSUInteger redrawn;
- (void)selectAnnotation:(PDFAnnotation *)annotation;
- (void)deSelectAll;
- (void)noteAnnotationEdit;
- (void)annotationAppearanceChanged:(PDFAnnotation *)annotation;
@end
@implementation Probe
- (NSRect)safeAreaRect { return self.bounds; }
- (void)setNeedsDisplay:(BOOL)flag { if (flag) self.redrawn += 1; [super setNeedsDisplay:flag]; }
- (void)layoutDocumentView {
    if (LaidOut) {
        Drawing = self == self.myDocument.myPDFKitView ? 0 : 1;
        [LaidOut addObject:Drawing ? @"second" : @"first"];
    }
    [super layoutDocumentView];
    if (LaidOut) {   // a page wider than the view moves sideways before macOS 27
        NSClipView *clip = self.documentView.enclosingScrollView.contentView;
        [clip scrollToPoint:NSMakePoint(NSMinX(clip.bounds) + 8, NSMinY(clip.bounds))];
    }
}
- (BOOL)annotationEditAllowed { return YES; }
- (PDFAnnotation *)selectedAnnotationForEditing { return _activeAnnotation; }
- (BOOL)isArrow:(PDFAnnotation *)a { return [a.type isEqualToString:@"Line"]; }
- (BOOL)isPopup:(PDFAnnotation *)a { return [a.type isEqualToString:@"Text"]; }
''' + seen + r'''- (BOOL)isTextLine:(PDFAnnotation *)a { return NO; }
- (BOOL)marksSeveralLines:(PDFAnnotation *)a { return NO; }
- (BOOL)isCircleOrSquare:(PDFAnnotation *)a { return NO; }
- (BOOL)selectedArrowHasEndAtPoint:(NSPoint)point isStart:(BOOL *)isStart { return NO; }
- (NSRect)resizeThumbForRect:(NSRect)rect rotation:(int)rotation { return NSZeroRect; }
- (void)specializeArrowAnnotation:(PDFAnnotation *)a {}
- (void)normalizeArrowAnnotation:(PDFAnnotation *)a {}
- (void)annotationChanged {}
- (NSUndoManager *)rotationUndoManager { return nil; }
- (void)delete:(id)sender {}
''' + tools + select + reflect + inside + down + drag + up + streams + note + r'''
@end

static NSEvent *Mouse(Probe *view, NSEventType type, NSPoint pagePoint, PDFPage *page)
{
    NSPoint point = [view convertPoint:[view convertPoint:pagePoint fromPage:page] toView:nil];
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0
                          windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}

static void Drag(Probe *view, PDFPage *page, PDFAnnotation *a, CGFloat dx, CGFloat dy)
{
    NSPoint start = NSMakePoint(NSMidX(a.bounds), NSMidY(a.bounds));
    [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, start, page)];
    [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + dx / 2, start.y + dy / 2), page)];
    [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + dx, start.y + dy), page)];
    [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, NSMakePoint(start.x + dx, start.y + dy), page)];
}

static NSString *Same(NSArray *before, NSArray *after)
{
    if (before.count != after.count) return [NSString stringWithFormat:@"%lu -> %lu annotations", (unsigned long)before.count, (unsigned long)after.count];
    for (NSUInteger i = 0; i < before.count; i++)
        if (before[i] != after[i]) return [NSString stringWithFormat:@"annotation %lu differs", (unsigned long)i];
    return nil;
}

static NSString *Names(PDFPage *page)
{
    NSMutableArray *names = [NSMutableArray array];
    for (PDFAnnotation *a in page.annotations) [names addObject:[a.type isEqual:@"Popup"] ? @"popup" : (a.userName ?: @"?")];
    return [names componentsJoinedByString:@","];
}

// One arrangement: the part edited, whether the other part shows the PDF in the window.
static void RunCase(NSString *name, BOOL split, BOOL secondShowsPDFOutOfWindow, BOOL editSecond)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 900) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    Probe *first = [[Probe alloc] initWithFrame:NSMakeRect(0, 450, 600, 450)];
    Probe *second = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 600, 450)];
    Owner *owner = [Owner new];
    owner.myPDFKitView = first; owner.myPDFKitView2 = second;
    first.myDocument = owner; second.myDocument = owner;
    PDFDocument *document = [PDFDocument new];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
    [image lockFocus]; [NSColor.whiteColor set]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [image unlockFocus];
    [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
    [window.contentView addSubview:first];
    first.document = document;
    if (split) {
        [window.contentView addSubview:second];
        second.document = document;
    } else if (secondShowsPDFOutOfWindow) {
        second.document = document;   // as after the PDF is read, the Preview not split
    }
    [first layoutDocumentView];
    [second layoutDocumentView];
    Probe *view = editSecond ? second : first;
    PDFPage *page = [document pageAtIndex:0];
    view->_editMode = YES;

    // New annotations: under, middle, over.
    [Log removeAllObjects];
    [view textAnnotation:nil];
    PDFAnnotation *under = page.annotations.lastObject; under.userName = @"under";
    [view deSelectAll];
    [view btextAnnotation:nil];
    PDFAnnotation *middle = page.annotations.lastObject; middle.userName = @"middle";
    NSRect lower = middle.bounds; lower.origin.y -= 200; middle.bounds = lower;
    [view deSelectAll];
    [view btextAnnotation:nil];
    PDFAnnotation *over = page.annotations.lastObject; over.userName = @"over";
    NSRect higher = over.bounds; higher.origin.y += 200; over.bounds = higher;
    Check([Names(page) isEqual:@"under,middle,over"] && first.document == document,
          [NSString stringWithFormat:@"%@: the new annotations are on the page (%@)", name, Names(page)]);
    // Putting a new one on its page is drawn by every part: it is put there once, and nothing is taken off.
    NSUInteger taken = [Log indexesOfObjectsPassingTest:^BOOL(NSString *e, NSUInteger i, BOOL *stop) { return [e hasPrefix:@"-"]; }].count;
    Check(Log.count == 3 && taken == 0,
          [NSString stringWithFormat:@"%@: each new annotation is put on the page once (%@)", name, [Log componentsJoinedByString:@" "]]);

    // Text typed in the popover.
    [view selectAnnotation:middle];
    TSAnnotationTextPopover *pop = [TSAnnotationTextPopover new];
    NSView *anchor = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
    [pop showForAnnotation:middle inView:view relativeToView:anchor];
    pop.textView.string = @"4444";
    [Log removeAllObjects];
    Probe *other = editSecond ? first : second;
    other.redrawn = 0;
    [pop finishWithReason:TSAnnotationTextFinishCommit];
    Check(!split || other.redrawn > 0, [NSString stringWithFormat:@"%@: after the popover, the other part is drawn again", name]);
    Check([middle.contents isEqual:@"4444"], [NSString stringWithFormat:@"%@: the popover's text goes into the annotation (%@)", name, middle.contents]);
    NSString *expected = split ? @"-middle -over +middle +over" : @"";
    Check([[Log componentsJoinedByString:@" "] isEqual:expected],
          [NSString stringWithFormat:@"%@: after the popover, put again: '%@', expected '%@'", name, [Log componentsJoinedByString:@" "], expected]);
    Check([Names(page) isEqual:@"under,middle,over"], [NSString stringWithFormat:@"%@: the order stays (%@)", name, Names(page)]);

    // A drag of the lowest one.
    [view deSelectAll];
    NSRect was = under.bounds;
    NSPoint start = NSMakePoint(NSMidX(was), NSMidY(was));
    [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, start, page)];
    Check(view->_activeAnnotation == under, [NSString stringWithFormat:@"%@: the click selects the annotation to drag", name]);
    [Log removeAllObjects];
    for (int k = 1; k <= 5; k++)
        [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + 10 * k, start.y - 8 * k), page)];
    Check(Log.count == 0, [NSString stringWithFormat:@"%@: nothing is put again while the mouse moves (%@)", name, [Log componentsJoinedByString:@" "]]);
    other.redrawn = 0;
    [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, NSMakePoint(start.x + 50, start.y - 40), page)];
    Check(!split || other.redrawn > 0, [NSString stringWithFormat:@"%@: after the drag, the other part is drawn again", name]);
    Check(NSMinX(under.bounds) > NSMinX(was) + 40 && NSMinY(under.bounds) < NSMinY(was) - 30,
          [NSString stringWithFormat:@"%@: the drag moves the annotation (%@ -> %@)", name, NSStringFromRect(was), NSStringFromRect(under.bounds)]);
    expected = split ? @"-under -middle -over +under +middle +over" : @"";
    Check([[Log componentsJoinedByString:@" "] isEqual:expected],
          [NSString stringWithFormat:@"%@: after the drag, put again: '%@', expected '%@'", name, [Log componentsJoinedByString:@" "], expected]);
    Check([Names(page) isEqual:@"under,middle,over"] && view->_activeAnnotation == under,
          [NSString stringWithFormat:@"%@: the order and the selection stay (%@)", name, Names(page)]);

    // A new note: TeXShop takes its popup off the page; putting it again does not bring the popup back.
    [view deSelectAll];
    [view popupAnnotation:nil];
    PDFAnnotation *note = page.annotations.lastObject;
    note.userName = @"note";
    NSRect noteBounds = note.bounds; noteBounds.origin.y -= 300; note.bounds = noteBounds;
    Check([note.type isEqual:@"Text"] && note.popup != nil && [page.annotations indexOfObjectIdenticalTo:note.popup] == NSNotFound,
          [NSString stringWithFormat:@"%@: a new note has a popup that is not on the page", name]);
    NSArray *before = [page.annotations copy];
    [view deSelectAll];
    Drag(view, page, note, 20, -20);
    NSString *differs = Same(before, page.annotations);
    Check(differs == nil, [NSString stringWithFormat:@"%@: dragging a note leaves the page's annotations as they were (%@: %@)", name, differs, Names(page)]);
    [view deSelectAll];
    Drag(view, page, under, 10, 10);
    differs = Same(before, page.annotations);
    Check(differs == nil, [NSString stringWithFormat:@"%@: dragging an annotation under a note leaves the popup off the page (%@: %@)", name, differs, Names(page)]);

    // A note read with its popup on the page keeps it there, once, in its place.
    PDFAnnotation *read = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(400, 100, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
    read.userName = @"read";
    PDFAnnotation *popup = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(430, 100, 120, 60) forType:PDFAnnotationSubtypePopup withProperties:nil];
    popup.userName = @"popup";
    read.popup = popup;
    [page addAnnotation:read];
    if ([page.annotations indexOfObjectIdenticalTo:popup] == NSNotFound)
        [page addAnnotation:popup];
    before = [page.annotations copy];
    [view deSelectAll];
    Drag(view, page, under, 10, 10);
    differs = Same(before, page.annotations);
    Check(differs == nil, [NSString stringWithFormat:@"%@: a note read with its popup keeps it on the page once, in its place (%@: %@)", name, differs, Names(page)]);

    // Notes read with their popup on the page, the popup right after the note, after another annotation,
    // or before the note: dragging the lowest annotation or the one over the popup, and Remove Image Streams (nothing selected, or
    // the one over the popup selected) leave the page's annotations in the order they were.
    NSArray *orders = @[@"under,note,popup,over", @"under,note,over,popup", @"under,popup,over,note"];
    NSArray *actions = @[@"drag", @"drag over", @"streams", @"streams with over selected"];
    for (NSString *order in orders)
        for (NSString *action in actions) {
            PDFDocument *read = [PDFDocument new];
            [read insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
            PDFPage *onPage = [read pageAtIndex:0];
            PDFAnnotation *low = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(80, 300, 100, 50) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
            low.userName = @"under"; low.contents = @"under";
            PDFAnnotation *noteRead = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(400, 100, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
            noteRead.userName = @"note";
            PDFAnnotation *popupRead = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(300, 300, 150, 60) forType:PDFAnnotationSubtypePopup withProperties:nil];
            popupRead.bounds = NSMakeRect(380, 300, 150, 60);
            popupRead.userName = @"popup";
            noteRead.popup = popupRead;
            PDFAnnotation *high = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(250, 300, 150, 60) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
            high.userName = @"over"; high.contents = @"over";
            [onPage addAnnotation:low];
            if ([order hasPrefix:@"under,popup"]) {
                [onPage addAnnotation:popupRead]; [onPage addAnnotation:high]; [onPage addAnnotation:noteRead];
            } else {
                [onPage addAnnotation:noteRead];
                if ([order hasSuffix:@"over,popup"]) { [onPage removeAnnotation:popupRead]; [onPage addAnnotation:high]; [onPage addAnnotation:popupRead]; }
                else [onPage addAnnotation:high];
            }
            NSString *what = [NSString stringWithFormat:@"%@, %@, %@", name, order, action];
            Check([Names(onPage) isEqual:order], [NSString stringWithFormat:@"%@: the page is set up (%@)", what, Names(onPage)]);
            first.document = read;
            if (split || secondShowsPDFOutOfWindow) second.document = read;
            [view deSelectAll];
            NSArray *was = [onPage.annotations copy];
            if ([action isEqual:@"drag"])
                Drag(view, onPage, low, 10, 10);
            else if ([action isEqual:@"drag over"])
                Drag(view, onPage, high, -10, -10);
            else {
                if ([action hasSuffix:@"selected"]) [view selectAnnotation:high];
                [view goToPage:onPage];
                [view removeStreams:nil];
            }
            NSString *moved = Same(was, onPage.annotations);
            Check(moved == nil && noteRead.popup == popupRead,
                  [NSString stringWithFormat:@"%@: the annotations stay in their order (%@: %@)", what, moved, Names(onPage)]);
        }
    first.document = document;
    if (split || secondShowsPDFOutOfWindow) second.document = document;

    // Remove Image Streams with nothing selected.
    [view deSelectAll];
    [view goToPage:page];
    [Log removeAllObjects];
    [view removeStreams:nil];
    BOOL putAgain = [Log containsObject:@"-under"] && [Log containsObject:@"+under"];
    Check(split ? putAgain : Log.count == 0,
          [NSString stringWithFormat:@"%@: Remove Image Streams puts the page's annotations again %@ (%@)", name, split ? @"while split" : @"never when not split", [Log componentsJoinedByString:@" "]]);
    differs = Same(before, page.annotations);
    Check(differs == nil, [NSString stringWithFormat:@"%@: Remove Image Streams leaves the page's annotations as they were (%@)", name, differs]);
    [window close];
}

static NSString *After(NSTimeInterval time, NSRunLoopMode mode)
{
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:time];
    NSTimer *awake = [NSTimer timerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *t) {}];
    [NSRunLoop.currentRunLoop addTimer:awake forMode:mode];
    while (end.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runMode:mode beforeDate:end];
    [awake invalidate];
    NSString *parts = [LaidOut componentsJoinedByString:@" "];
    [LaidOut removeAllObjects];
    return parts;
}

// Before macOS 27, and on it: the parts that lay their pages out anew.
static void RunLayout(NSString *name, BOOL split, BOOL editSecond, BOOL newer)
{
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 900) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    Probe *first = [[Probe alloc] initWithFrame:NSMakeRect(0, 450, 600, 450)];
    Probe *second = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 600, 450)];
    Owner *owner = [Owner new];
    owner.myPDFKitView = first; owner.myPDFKitView2 = second;
    first.myDocument = owner; second.myDocument = owner;
    PDFDocument *document = [PDFDocument new];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
    [image lockFocus]; [NSColor.whiteColor set]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [image unlockFocus];
    for (int i = 0; i < 5; i++) [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    [window.contentView addSubview:first];
    if (split) [window.contentView addSubview:second];
    for (Probe *part in split ? @[first, second] : @[first]) {
        part.document = document; part.displayMode = kPDFDisplaySinglePageContinuous; part.scaleFactor = 1.3;
        [part goToDestination:[[PDFDestination alloc] initWithPage:[document pageAtIndex:2] atPoint:NSMakePoint(30, 500)]];
        [part layoutSubtreeIfNeeded];
    }
    Probe *view = editSecond ? second : first;
    PDFPage *page = [document pageAtIndex:2];
    view->_editMode = YES;
    Newer = newer;
    LaidOut = [NSMutableArray array];
    BOOL breaks = first.displaysPageBreaks;
    NSMutableArray *places = [NSMutableArray array];
    for (Probe *part in @[first, second]) {
        NSClipView *clip = part.documentView.enclosingScrollView.contentView;
        [clip scrollToPoint:NSMakePoint(NSMinX(clip.bounds) + 9, NSMinY(clip.bounds) + 3)];
        [places addObject:@(clip.bounds.origin)];
    }
    BOOL laidOut = split && !newer;
    NSString *both = laidOut ? (editSecond ? @"first second" : @"second first") : @"";
    void (^expect)(NSString *, NSString *, NSString *) = ^(NSString *what, NSString *parts, NSString *wanted) {
        Check([parts isEqual:wanted], [NSString stringWithFormat:@"%@: %@ lays out '%@', expected '%@'", name, what, parts, wanted]);
    };
    void (^drawn)(NSString *) = ^(NSString *what) {
        if (!laidOut) return;
        NSMutableDictionary *wanted = [NSMutableDictionary dictionary];
        for (PDFAnnotation *each in page.annotations) wanted[Key(each)] = Look(each);
        for (int i = 0; i < 2; i++)
            Check([Drawn[i] isEqual:wanted], [NSString stringWithFormat:@"%@: %@: the %@ part draws %@, and the page has %@", name, what, i ? @"second" : @"first", Drawn[i].allValues, wanted.allValues]);
    };
    for (int i = 0; i < 2; i++) Drawn[i] = [NSMutableDictionary dictionary];
    Drawing = split ? 1 : 0;
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, 300, 120, 60) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
    a.userName = @"a";
    [view putNewAnnotation:a onPage:page withoutPopup:NO];
    expect(@"a new annotation", After(0.15, NSDefaultRunLoopMode), both);
    drawn(@"the first annotation of the page");
    // Two at once, as Highlight does for two lines, and both taken off at once by Undo.
    NSMutableArray<PDFAnnotation *> *lines = [NSMutableArray array];
    for (int i = 0; i < 2; i++) {
        PDFAnnotation *line = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(300, 500 + 20 * i, 90, 12) forType:PDFAnnotationSubtypeHighlight withProperties:nil];
        line.userName = i ? @"line 2" : @"line 1";
        [lines addObject:line];
        [view putNewAnnotation:line onPage:page withoutPopup:NO];
    }
    expect(@"two annotations at once", After(0.15, NSDefaultRunLoopMode), both);
    drawn(@"two annotations at once");
    [view annotationHistoryWillRemove:a];
    [page removeAnnotation:a];
    After(0.15, NSDefaultRunLoopMode);
    drawn(@"the lowest annotation taken off");
    TSAnnotationArrangePage(page, @[a, lines[0], lines[1]]);
    [view annotationHistoryShow:a];
    After(0.15, NSDefaultRunLoopMode);
    drawn(@"the lowest annotation back in its place");
    Check([Names(page) isEqual:@"a,line 1,line 2"], [NSString stringWithFormat:@"%@: the order of the page stays: %@", name, Names(page)]);
    // Remove Image Streams changes all of them, also when the first one is deleted right after it, and when
    // the first one is just about to be drawn.
    for (int late = 0; late < 2; late++) {
        for (int i = 0; i < 2 && laidOut; i++)
            for (PDFAnnotation *line in lines) Drawn[i][Key(line)] = @"its stream";
        if (late) {
            [view annotationAppearanceChanged:a];
            for (int i = 0; i < 2 && laidOut; i++)
                for (PDFAnnotation *line in lines) Drawn[i][Key(line)] = @"its stream";
            [NSThread sleepForTimeInterval:0.26];
        }
        [view removeStreams:nil];
        [view annotationHistoryWillRemove:a];
        [page removeAnnotation:a];
        After(0.15, NSDefaultRunLoopMode);
        drawn(late ? @"the streams of all removed while the first waits to be drawn" : @"the streams of all removed and the lowest annotation taken off");
        TSAnnotationArrangePage(page, @[a, lines[0], lines[1]]);
        [view annotationHistoryShow:a];
        After(0.15, NSDefaultRunLoopMode);
    }
    // Another annotation changes when those before are just about to be drawn.
    lines[1].bounds = NSOffsetRect(lines[1].bounds, 5, 5);
    [view annotationAppearanceChanged:lines[1]];
    [NSThread sleepForTimeInterval:0.26];
    a.color = NSColor.greenColor;
    [view annotationAppearanceChanged:a];
    After(0.15, NSDefaultRunLoopMode);
    drawn(@"two annotations changed one after the other");
    for (PDFAnnotation *line in lines) { [view annotationHistoryWillRemove:line]; [page removeAnnotation:line]; }
    expect(@"two annotations undone at once", After(0.15, NSDefaultRunLoopMode), both);
    drawn(@"two annotations undone at once");
    Check([Names(page) isEqual:@"a"], [NSString stringWithFormat:@"%@: what was taken off stays off: %@", name, Names(page)]);
    [view selectAnnotation:a];
    for (int i = 0; i < 4; i++) { a.color = i % 2 ? NSColor.redColor : NSColor.blueColor; [view noteAnnotationEdit]; After(0.005, NSDefaultRunLoopMode); }
    expect(@"a row of changes", After(0.15, NSDefaultRunLoopMode), both);
    drawn(@"a row of changes");
    // A color is chosen in the Colors panel while the mouse is tracked.
    [view noteAnnotationEdit];
    expect(@"a change while the mouse is down elsewhere", After(0.15, NSEventTrackingRunLoopMode), both);
    for (NSUInteger i = 0; i < (split ? 2 : 1); i++) {
        Probe *part = i ? second : first;
        NSPoint now = part.documentView.enclosingScrollView.contentView.bounds.origin, was = [places[i] pointValue];
        Check(hypot(now.x - was.x, now.y - was.y) < 0.5 && part.displaysPageBreaks == breaks,
              [NSString stringWithFormat:@"%@: the page stays where it is (%@ -> %@)", name, NSStringFromPoint(was), NSStringFromPoint(now)]);
    }
    NSPoint start = NSMakePoint(NSMidX(a.bounds), NSMidY(a.bounds));
    [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, start, page)];
    expect(@"a click", After(0.1, NSDefaultRunLoopMode), @"");
    for (int i = 1; i <= 3; i++)
        [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + 10 * i, start.y - 10 * i), page)];
    expect(@"a drag", After(0.1, NSDefaultRunLoopMode), both);
    [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, NSMakePoint(start.x + 30, start.y - 30), page)];
    expect(@"the end of a drag", After(0.15, NSDefaultRunLoopMode), both);
    drawn(@"the end of a drag");
    [view annotationHistoryWillRemove:a];
    [page removeAnnotation:a];
    expect(@"a new annotation undone", After(0.15, NSDefaultRunLoopMode), both);
    drawn(@"the only annotation taken off");
    Check(page.annotations.count == 0, [NSString stringWithFormat:@"%@: the only annotation stays off", name]);
    // A color is being chosen for a while: seen in the meantime, and not at every change.
    [page addAnnotation:a];
    [view selectAnnotation:a];
    After(0.15, NSDefaultRunLoopMode);
    NSUInteger during = 0;
    for (int i = 0; i < 40; i++) { [view noteAnnotationEdit]; during += [[After(0.015, NSDefaultRunLoopMode) componentsSeparatedByString:@" "] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]].count; }
    Check(laidOut ? during >= 2 && during <= 8 : during == 0, [NSString stringWithFormat:@"%@: while changes go on, the parts lay out %lu times", name, (unsigned long)during]);
    After(0.15, NSDefaultRunLoopMode);
    // A change in one part, and at once a drag in the other.
    Probe *other = editSecond ? first : second;
    if (split) {
        other->_editMode = YES;
        [other selectAnnotation:a];
        [other noteAnnotationEdit];
        start = NSMakePoint(NSMidX(a.bounds), NSMidY(a.bounds));
        [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, start, page)];
        [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + 10, start.y + 10), page)];
        expect(@"a drag right after a change in the other part", After(0.15, NSDefaultRunLoopMode), both);
        [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, NSMakePoint(start.x + 10, start.y + 10), page)];
        After(0.15, NSDefaultRunLoopMode);
        // A change, and at once another PDF or the end of the split.
        [first selectAnnotation:a];
        [first noteAnnotationEdit];
        PDFDocument *reread = [PDFDocument new];
        [reread insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
        first.document = reread; second.document = reread;
        expect(@"a change before another PDF is read", After(0.15, NSDefaultRunLoopMode), @"");
        first.document = document; second.document = document;
        for (Probe *part in @[first, second]) part->_activeAnnotation = a;
        [first noteAnnotationEdit];
        [second removeFromSuperview];
        expect(@"a change before the end of the split", After(0.15, NSDefaultRunLoopMode), laidOut ? @"first" : @"");
        // Changed in the second part, which then goes away with its PDF, as in TSPreviewWindow.
        [window.contentView addSubview:second];
        After(0.05, NSDefaultRunLoopMode);
        [second noteAnnotationEdit];
        [second removeFromSuperview];
        second.document = nil;
        [LaidOut removeAllObjects];   // PDFKit lays out the pages it no longer shows
        expect(@"a change in the second part before the end of the split", After(0.15, NSDefaultRunLoopMode), laidOut ? @"first" : @"");
    }
    LaidOut = nil;
    Newer = YES;
    [window close];
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    Log = [NSMutableArray array];
    Method add = class_getInstanceMethod(PDFPage.class, @selector(addAnnotation:));
    Method remove = class_getInstanceMethod(PDFPage.class, @selector(removeAnnotation:));
    originalAdd = method_setImplementation(add, (IMP)LoggedAdd);
    originalRemove = method_setImplementation(remove, (IMP)LoggedRemove);

    RunCase(@"split, top part", YES, NO, NO);
    RunCase(@"split, bottom part", YES, NO, YES);
    RunCase(@"not split", NO, NO, NO);
    RunCase(@"not split, second part keeps the PDF", NO, YES, NO);

    RunLayout(@"older system, top part", YES, NO, NO);
    RunLayout(@"older system, bottom part", YES, YES, NO);
    RunLayout(@"older system, not split", NO, NO, NO);
    RunLayout(@"newer system", YES, NO, YES);

    if (failures) { printf("%d failures\n", failures); return 1; }
    puts("PASS: split, both parts draw new, retyped and dragged annotations as they are now (top and bottom part); not split, nothing is put again");
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='texshop-annotation-split-redraw-') as tmp:
    p = Path(tmp)
    (p / 'main.m').write_text(source, encoding='utf-8')
    (p / 'TSAnnotationHistory.m').write_text(history, encoding='utf-8')
    (p / 'TSAnnotationTextPopover.m').write_text(popover, encoding='utf-8')
    preview = source_file(root, 'TSAnnotationTextPopover.m').parent
    build = subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-I', str(preview), '-fobjc-arc', '-w', '-mmacosx-version-min=14.0',
                            '-framework', 'Cocoa', '-framework', 'Quartz', str(p / 'main.m'), str(p / 'TSAnnotationTextPopover.m'),
                            str(source_file(root, 'TSAnnotationGuard.m')), str(p / 'TSAnnotationHistory.m'), '-o', str(p / 'probe')],
                           capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-2000:])
    result = subprocess.run([str(p / 'probe')], timeout=60, capture_output=True, text=True,
                            env={'TMPDIR': tmp, 'HOME': tmp, 'CFFIXED_USER_HOME': tmp, 'PATH': '/usr/bin:/bin'})
    print(result.stdout, end='')
    if mutation:
        if not require_failed_check(mutation, result):
            sys.exit(f'FAIL: mutation {mutation} was not detected')
        sys.exit(0)
    if result.returncode:
        print(result.stderr[-3000:], end='')
        sys.exit(f'FAIL: the probe ended with status {result.returncode}')
