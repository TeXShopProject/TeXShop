#!/usr/bin/env python3
"""Undo and Redo of the annotations in the Preview (Issue #92), with the production code and nothing on screen.

Builds the production tools, annotationMouseDown:/Dragged:/Up:, delete:, changeColor:, changeFont:,
removeStreams:, noteAnnotationEdit and the Undo and Redo methods of MyPDFKitView-Annotations.m, undo:,
redo: and the Undo and Redo menu items of MyPDFKitView.m, TSAnnotationHistory.m, TSAnnotationGuard.m and
TSAnnotationTextPopover.m into two PDFView stand-ins in a window that is never shown, and checks, not split
and split (edited in the top part or in the bottom part, undone in the same part or in the other one):
- adding (a tool), deleting, moving, resizing, changing the text (popover), the color (Colors panel) and the
  font (Fonts panel) are each undone and redone; the Edit menu says "Undo Add Annotation" and so on;
- a deleted annotation comes back in its place among the others; a note made by TeXShop comes back without
  its popup, a note read with its popup on the page comes back with it, both in their places;
- after Undo or Redo the part that did it selects the annotation that is on the page; an annotation that
  goes off its page is selected in no part, and its text being edited is dropped;
- color changes that follow each other closely are one action, one that comes later is another;
- unsaved or not: back to how the annotations were saved counts as saved (no question when closing),
  away from it as unsaved; "Don't Save" given before an Undo no longer lets the PDF be discarded;
- while typesetting may replace the PDF, Undo and Redo of the annotations are refused (the menu item is
  off and nothing changes), Undo of a page turn still works;
- in edit mode a double click opens the text of a text, a note or a commented highlight; a single or a
  third click, one that moved the annotation, or one on a shape or a highlight without a comment does not;
- once no part shows the PDF any more, and after Remove Image Streams, the actions of its annotations
  leave the history; a page turn stays;
- the seven names are in each of the 12 Localizable.strings.

--mutation NAME breaks a production line, and the checks must fail.
"""
import subprocess, sys, tempfile
from mutation_outcome import broken, not_made, require_failed_check, replace_counted
from pathlib import Path
from source_tree import source_file

root = Path(__file__).resolve().parents[1]
s = (root / 'Sources/Preview/MyPDFKitView-Annotations.m').read_text(encoding='utf-8')
kit = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='utf-8')
files = {n: source_file(root, n).read_text(encoding='utf-8')
         for n in ('TSAnnotationHistory.m', 'TSAnnotationGuard.m', 'TSAnnotationTextPopover.m', 'TSAnnotationAutosaver.m')}

MUTATIONS = {
    'arrow-start-not-dragged': ('s', '            _resizeLineUsingStart = atStart;\n', '            _resizeLineUsingStart = NO;\n'),
    'arrow-head-follows-start': ('s', '                    deltaX = - deltaX;\n', '                    deltaX = 0;\n'),
    'arrow-farther-end': ('s', '            < hypot(', '            > hypot('),
    'arrow-end-in-frame-only': ('s', '        newActiveAnnotation = _activeAnnotation;\n', '        ;\n'),
    'arrow-moves-when-selected': ('s', 'NSMakeRect(bounds.origin.x + startPoint.x, bounds.origin.y + startPoint.y, size.width', 'NSMakeRect(bounds.origin.x, bounds.origin.y, size.width'),
    'arrow-jumps-when-moved': ('s', '        _clickDelta.x = pagePoint.x - _wasBounds.origin.x;\n', '        _clickDelta.x = pagePoint.x - CGRectStandardize(_wasBounds).origin.x;\n'),
    'arrowhead-color-kept': ('TSAnnotationHistory.m', '\n        || [type isEqualToString:@"Line"]', ''),
    'old-pdf-kept': ('kit', '    TSAnnotationHistoryForgetAllBut(undo, shown);\n', ''),
    'undo-while-locked': ('kit', '    return !TSAnnotationHistoryIsNext(undo, redo) || TSAnnotationEditingAllowed(self.document);\n', '    return YES;\n'),
    'menu-without-lock': ('kit', '        return enabled;\n', '        return isUndo ? undo.canUndo : undo.canRedo;\n'),
    'title-before-forgetting': ('kit', '        BOOL enabled = [self mayUndoOrRedo:!isUndo];\n        anItem.title = isUndo ? undo.undoMenuItemTitle : undo.redoMenuItemTitle;\n',
                                '        anItem.title = isUndo ? undo.undoMenuItemTitle : undo.redoMenuItemTitle;\n        BOOL enabled = [self mayUndoOrRedo:!isUndo];\n'),
    'no-acting-view': ('kit', '    TSAnnotationHistorySetActingView(self);\n', ''),
    'change-keeps-content': ('TSAnnotationHistory.m', '    TSAnnotationRestoreContent(document, after ? record.contentAfter : record.contentBefore);\n', ''),
    'presence-keeps-content': ('TSAnnotationHistory.m', '    TSAnnotationRestoreContent(document, present ? record.contentWith : record.contentWithout);\n', ''),
    'no-coalescing': ('TSAnnotationHistory.m', 'now - marker.lastChangeTime < 1.0', 'now - marker.lastChangeTime < 0.0'),
    'coalesce-always': ('TSAnnotationHistory.m', 'now - marker.lastChangeTime < 1.0', 'now - marker.lastChangeTime < 1000.0'),
    'back-at-end': ('TSAnnotationHistory.m', '            [order insertObject:each atIndex:at];\n', '            [order addObject:each];\n'),
    'popup-not-coming': ('TSAnnotationHistory.m', '        return @[annotation, popup];\n', '        return @[annotation];\n'),
    'look-without-color': ('TSAnnotationHistory.m', '    if (!TSSame(now.color, self.color))\n', '    if (NO)\n'),
    'dirty-by-generation': ('TSAnnotationGuard.m', '    return state != nil && state.content != state.savedContent;\n',
                            '    return state != nil && state.editGeneration != state.savedGeneration;\n'),
    'restore-keeps-generation': ('TSAnnotationGuard.m', '    TSAnnotationSetContent(state, content);\n', '    state.content = content;\n'),
    'selection-kept': ('s', '            part->_activeAnnotation = NULL;\n', ''),
    'text-kept': ('s', '    [self.myDocument annotationWillBeRemoved: annotation];\n    if (popup != nil)\n', '    if (popup != nil)\n'),
    'popup-after-note': ('s', '        if (popup != nil && [order indexOfObjectIdenticalTo: popup] != NSNotFound)\n            [page removeAnnotation: popup];\n        [page removeAnnotation: removed];\n',
                         '        [page removeAnnotation: removed];\n        if (popup != nil && [order indexOfObjectIdenticalTo: popup] != NSNotFound)\n            [page removeAnnotation: popup];\n'),
    'history-popup-after-note': ('TSAnnotationHistory.m', '            if (popup != nil && [now indexOfObjectIdenticalTo:popup] != NSNotFound)\n', '            if (NO)\n'),
    'popup-selection-kept': ('s', ' || (popup != nil && part->_activeAnnotation == popup)', ''),
    'delete-deselects-here-only': ('s', '        [self annotationHistoryWillRemove: removed];\n', '        [self.myDocument annotationWillBeRemoved: removed];\n'),
    'empty-page-keeps-selection': ('s', '        // A selection left on another page, or on one taken off in the other part, goes.\n        [self selectAnnotation: NULL];\n', ''),
    'stale-delete-edits': ('s', '        if (page == nil || [order indexOfObjectIdenticalTo: removed] == NSNotFound)\n', '        if (page == nil)\n'),
    'not-selected-after': ('s', '        [self selectAnnotation: annotation];\n        // An open Fonts panel', '        // An open Fonts panel'),
    'streams-kept': ('s', '          TSAnnotationHistoryForget([self annotationUndoManager], [self document]);\n', ''),
    'double-click-opens-nothing': ('s', '            if (opensText)\n                [self.myDocument editAnnotationText: self];\n', ''),
    'any-click-opens': ('s', '[theEvent clickCount] == 2 && _dragAnnotation', '_dragAnnotation'),
    'third-click-opens': ('s', '[theEvent clickCount] == 2 && _dragAnnotation', '[theEvent clickCount] >= 2 && _dragAnnotation'),
    'drag-opens': ('s', '                && _dragEditContent == _dragContent && [TSAnnotationTextPopover', '                && [TSAnnotationTextPopover'),
    'shape-opens': ('s', '_dragEditContent == _dragContent && [TSAnnotationTextPopover canEditAnnotation: _activeAnnotation];', '_dragEditContent == _dragContent;'),
    'drag-not-recorded': ('s', '        TSAnnotationHistoryRecordChange(self, moved, before,', '        if (0) TSAnnotationHistoryRecordChange(self, moved, before,'),
    'drag-undo-allowed': ('kit', '        if ([part isKindOfClass:[MyPDFKitView class]] && [(MyPDFKitView *)part annotationDragUnderway])\n            return NO;\n', ''),
    'arrow-specialized-again': ('s', '        if (NSEqualPoints(theAnnotation.startPoint, NSZeroPoint))\n            return;\n', ''),
    'no-color-kept': ('TSAnnotationHistory.m', '    if (!TSSame(now.color, self.color))\n        annotation.color = self.color ?: NSColor.clearColor;\n',
                      '    if (self.color && !TSSame(now.color, self.color))\n        annotation.color = self.color;\n'),
    'return-drag-unsaved': ('s', '            TSAnnotationRestoreContent([self document], _dragContent);\n', '            ;\n'),
    'drag-after-end': ('s', '    if (_mouseDownInAnnotation && (_dragLook == nil || _activeAnnotation == nil || _activeAnnotation != _dragAnnotation\n                                   || [[_dragAnnotation page] document] != [self document]))\n', '    if (0)\n'),
    'delete-ends-no-drag': ('s', '        // A drag going on is an action of its own before the deletion.\n        [self annotationWillChange];\n', ''),
    'addition-not-told': ('s', '    TSAnnotationNoteAddition([self document], annotation, page, order);\n', '    TSAnnotationNoteEdit([self document]);\n'),
    'removal-not-told': ('s', '        TSAnnotationNoteRemoval([self document], removed, page, order);\n', '        TSAnnotationNoteEdit([self document]);\n'),
    'any-change-kept': ('TSAnnotationGuard.m', 'annotation != nil && TSHas(additions.added, annotation) ? additions : nil', 'additions'),
    'change-not-known': ('TSAnnotationGuard.m', 'annotation != nil && TSHas(additions.added, annotation) ? additions : nil', 'nil'),
    'text-change-not-told': ('TSAnnotationTextPopover.m', 'TSAnnotationNoteChange(_boundDocument, annotation)', 'TSAnnotationNoteEdit(_boundDocument)'),
    'saved-base-not-new': ('TSAnnotationGuard.m', 'state.content == state.savedContent ? nil : state.additions', 'state.additions'),
    'pages-not-compared': ('TSAnnotationGuard.m', '        allBack = TSSameOrder(before.pages[i].annotations, before.orders[i]);\n', '        ;\n'),
    'streams-keep-additions': ('TSAnnotationHistory.m', '    TSAnnotationForgetAdditions(document);\n', ''),
    'drag-not-ended-by-another-window': ('kit', '        [self endAnnotationDrag];\n        _dragging = NO;\n', ''),
    'dragging-left-by-another-window': ('kit', '        [self endAnnotationDrag];\n        _dragging = NO;\n', '        [self endAnnotationDrag];\n'),
    'loss-keeps-additions': ('TSAnnotationGuard.m', '    state.savedContent = NSNotFound;\n    state.additions = nil;\n', '    state.savedContent = NSNotFound;\n'),
    'lines-made-one-box': ('s', '    else if ([self isTextLine: _activeAnnotation] && _resizing)\n', '    else if ([self isTextLine: _activeAnnotation])\n'),
    'lines-resized': ('s', ' || [self marksSeveralLines: _activeAnnotation])\n            _resizing = NO;', ')\n            _resizing = NO;'),
    'resized-back-keeps-box': ('s', '        if (_dragLook != nil && NSEqualRects(bounds, _dragLook.bounds))\n', '        if (NO)\n'),
    'mark-rounded': ('s', '                    newBounds.origin.x = _wasBounds.origin.x;\n                if', '                    ;\n                if'),
    'clear-background-edits': ('s', ' && [_activeAnnotation color] == nil && [theColor alphaComponent] == 0)', ' && NO)'),
    'popover-commit-late': ('s', '    [TSAnnotationTextPopover finishPendingOutsideClicks];\n', ''),
    'mode-ends-no-drag': ('s', '        [self endAnnotationDrag];\n        _mouseDownInAnnotation = NO;\n        _dragging = NO;\n        [self deSelectAll];\n', '        [self deSelectAll];\n'),
    'document-change-keeps-drag': ('kit', '    if (document != previousDocument)\n        [self annotationDocumentWillChange];\n', ''),
    'streams-record-drag': ('s', '    for (MyPDFKitView *part in [self annotationParts])\n        [part cancelAnnotationDrag];\n', '    [self annotationWillChange];\n'),
    'drag-on-old-pdf': ('s', '\n                                   || [[_dragAnnotation page] document] != [self document]))', '))'),
    'stale-drag-blocks': ('s', '    return _mouseDownInAnnotation && _dragLook != nil && [[_dragAnnotation page] document] == [self document];\n', '    return _mouseDownInAnnotation;\n'),
    'delete-not-recorded': ('s', '        TSAnnotationHistoryRecordDelete(self, removed, page, order, contentBefore);\n', ''),
    'add-not-recorded': ('s', '        TSAnnotationHistoryRecordAdd(self, annotation, contentBefore);\n', '        ;\n'),
    'text-not-recorded': ('TSAnnotationTextPopover.m', '            [(id<TSAnnotationSelecting>)view annotationTextChanged:annotation from:before content:contentBefore];', ';'),
    'edit-mode-jumps': ('s', '    _editMode = edit;\n    \n    if (! _editMode)\n', '    _editMode = edit;\n    [self goToPage: self.currentPage];\n    if (! _editMode)\n'),
    'date-not-set': ('TSAnnotationHistory.m', '    annotation.modificationDate = dateAfter;\n', ''),
    'later-date-lost': ('TSAnnotationHistory.m', '        last.dateAfter = dateAfter;\n', ''),
    'date-not-told': ('TSAnnotationHistory.m', '        [NSNotificationCenter.defaultCenter postNotificationName:TSAnnotationsDidChangeNotification object:annotation.page.document];\n', '        (void)0;\n'),
    'date-not-undone': ('TSAnnotationHistory.m', '    record.annotation.modificationDate = after ? record.dateAfter : record.dateBefore;\n', ''),
    'font-not-remembered': ('s', '            [[self annotationToolMemory] noteTrait: TSAnnotationToolFont ofAnnotation: _activeAnnotation\n                                              tool: [[self annotationToolMemory] toolOfAnnotation: _activeAnnotation]];\n', ''),
    'tool-after-color': ('s', '        TSAnnotationToolName tool = [[self annotationToolMemory] toolOfAnnotation: _activeAnnotation];\n        [_activeAnnotation setColor: theColor];\n',
                         '        [_activeAnnotation setColor: theColor];\n        TSAnnotationToolName tool = [[self annotationToolMemory] toolOfAnnotation: _activeAnnotation];\n'),
    'font-not-recorded': ('s', '            TSAnnotationHistoryRecordChange(self, _activeAnnotation, before, TSAnnotationChangeFont, contentBefore);\n', ''),
}
mutation = sys.argv[sys.argv.index('--mutation') + 1] if '--mutation' in sys.argv else None
if mutation:
    where, old, new = MUTATIONS[mutation]
    if where == 'kit':
        kit = replace_counted(kit, old, new, mutation)
    elif where == 's':
        s = replace_counted(s, old, new, mutation)
    else:
        files[where] = replace_counted(files[where], old, new, mutation)

def between(text, start, end):
    a = text.index(start)
    return text[a:text.index(end, a)]

tools = between(s, '// A new annotation with nothing selected goes to the middle', '/*\n- (void)popupAnnotation')
select = between(s, '- (void) selectAnnotation: (PDFAnnotation *) annotation', '- (void) annotationChanged')
rect = between(s, 'static NSRect RectPlusScale', '\n}\n') + '\n}\n'
reflect = between(s, '- (void) reflectFont', '// ----------------------------------------------------------------------------------------------------------- changeFont')
inside = between(s, '- (BOOL) specialPointInRect: (NSPoint)point : (NSRect)bounds', '- (void) setEditMode: (id)sender')
seen = between(s, '// PDFKit does not draw a closed Popup annotation', '- (BOOL) isTextLine')
down = between(s, '- (BOOL)annotationMouseDown: (NSEvent *)theEvent', '// -------------------------------------------------------------------------------------------------------- mouseDragged')
drag = between(s, '- (BOOL) annotationMouseDragged: (NSEvent *)theEvent', '// ------------------------------------------------------------------------------------------------------------- mouseUp')
up = between(s, '- (BOOL) annotationMouseUp: (NSEvent *)theEvent', '// ------------------------------------------------------------------------------------------------------------- keyDown')
delete = between(s, '- (void) delete: (id) sender', '\n}\n') + '\n}\n'
font = between(s, '- (void) changeFont: (id) sender', '\n}\n') + '\n}\n'
color = between(s, '- (void) changeColor: (id) sender', '\n}\n') + '\n}\n'
arrows = between(s, '- (void)normalizeArrowAnnotation:', '// The routine below reverses') + between(s, '- (void)specializeArrowAnnotation:', '- (void)endTheSheetWithOK')
textline = between(s, '- (BOOL) isTextLine', '// Note: The arrow annotation will be treated')
changed = between(s, '- (void) annotationChanged', '// --------------------------------------------------------------------------------------------------------- setEditMode')
ends = between(s, '- (NSRect) lineEndRectFromBounds:', '- (NSRect) lineEndRectFromBoundsRestricted:')
thumb = between(s, '- (NSRect) resizeThumbForRect: (NSRect) inRect rotation:', '- (NSRect) resizeThumbForRectSmall')
streams = between(s, '- (void) removeStreams', '\n}\n') + '\n}\n'
allowed = between(s, '- (BOOL) annotationEditAllowed', '\n}\n') + '\n}\n'
note = between(s, '- (void) noteAnnotationEdit', '\n@end')
undo = between(kit, '- (void)undo:(id)sender', '// Rotate All Page Views Clockwise')
keys = between(s, '- (BOOL)annotationKeyDown:', '// -------------------------------------------------------------------------------------------------------------- delete')
mode = between(s, '- (void) applyAnnotationEditMode:', '- (BOOL) annotationEditMode')
moved = between(kit, '- (void)viewWillMoveToWindow:', '\n}\n') + '\n}\n'
documentChange = between(kit, '    PDFDocument *previousDocument = self.document;\n', '    TSPreviewSetDocument(').split('\n', 1)[1]
menu = between(kit, '        NSUndoManager *undo = [self rotationUndoManager];\n        BOOL isUndo = anItem.action == @selector(undo:);',
               '    if (anItem.action == @selector(displayChoicesPanel:))')
menu = menu[:menu.rindex('    }')]

# The names in the Edit menu, in each language.
NAMES = ['Add Annotation', 'Delete Annotation', 'Move Annotation', 'Resize Annotation', 'Change Annotation Text',
         'Change Annotation Color', 'Change Annotation Font']
strings_failures = []
for path in sorted((root / 'Resources/Interfaces').glob('*.lproj/Localizable.strings')):
    text = path.read_text(encoding='utf-8')
    for key in NAMES:
        if text.count(f'"{key}" = "') != 1:
            strings_failures.append(f'{path.parent.name}: "{key}" is not there once')
ja = (root / 'Resources/Interfaces/ja.lproj/Localizable.strings').read_text(encoding='utf-8')
for key, word in zip(NAMES, ['注釈を追加', '注釈を削除', '注釈を移動', '注釈のサイズを変更', '注釈のテキストを変更', '注釈の色を変更', '注釈のフォントを変更']):
    if f'"{key}" = "{word}";' not in ja:
        strings_failures.append(f'ja: "{key}" is not "{word}"')
for f in strings_failures:
    print('FAIL:', f)

source = r'''#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TestAppKitIsolation.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationAutosaver.h"
#import "TSAnnotationHistory.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationTextPopover.h"
#import "TSFontKeyZoom.h"
#import "AnnotationToolMemoryFixture.h"
#import "TSAnnotationList.h"
static int failures;
static int beeps;
#define NSBeep() (beeps++)
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static void TSContentWidthNoteAnnotationChange(PDFDocument *document) {}
void TSAnnotationNoteCreation(PDFAnnotation *annotation) {}

@interface Owner : NSObject
@property(strong) PDFView *myPDFKitView;
@property(strong) PDFView *myPDFKitView2;
@property(strong) NSUndoManager *undo;
@property(strong) NSMutableArray *removed;
@property int edits;
// The window of the text being written.
@property(strong) TSAnnotationTextPopover *writing;
// The page box of Preview › Page Box: CropBox, as in a new document.
@property PDFDisplayBox previewDisplayBox;
- (BOOL)useFullSplitWindow;
- (NSWindow *)fullSplitWindow;
@end
@implementation Owner
- (instancetype)init { if ((self = [super init])) _previewDisplayBox = kPDFDisplayBoxCropBox; return self; }
- (BOOL)useFullSplitWindow { return NO; }
- (NSWindow *)fullSplitWindow { return nil; }
- (void)annotationWillBeRemoved:(PDFAnnotation *)annotation { [self.removed addObject:annotation]; }
- (void)closeAnnotationNote {}
- (void)editAnnotationText:(id)sender { self.edits++; }
- (void)keepPendingAnnotationText { if ([self.writing hasUncommittedTextForDocument:self.myPDFKitView.document]) [self.writing commitBeforeSaving]; }
- (void)annotationTextMayHaveChanged { [self.writing annotationMayHaveChanged]; }
- (void)keepAnnotationTextOf:(PDFAnnotation *)annotation { if (self.writing.boundAnnotation == annotation) [self.writing commitBeforeSaving]; }
@end
#define MyPDFKitView Probe
''' + rect + r'''
@interface Probe : PDFView <TSAnnotationSelecting, TSAnnotationHistoryView> {
@public
    NSView *pinnedLinkPreview;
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
@property BOOL handlingLink;
- (void)doKillPopup;
@property(strong) Owner *myDocument;
@property(strong) NSWindow *myPDFWindow;
- (void)selectAnnotation:(PDFAnnotation *)annotation;
- (void)deSelectAll;
- (void)noteAnnotationEdit;
- (void)annotationAppearanceChanged:(PDFAnnotation *)annotation;
- (BOOL)mayUndoOrRedo:(BOOL)redo;
@end
static int jumps;
@implementation Probe
- (void)goToPage:(PDFPage *)page { jumps++; [super goToPage:page]; }
- (NSRect)safeAreaRect { return self.bounds; }
- (NSUndoManager *)rotationUndoManager { return self.myDocument.undo; }
- (PDFAnnotation *)selectedAnnotationForEditing { return _activeAnnotation; }
- (BOOL)isArrow:(PDFAnnotation *)a { return [a.type isEqualToString:@"Line"]; }
- (BOOL)isPopup:(PDFAnnotation *)a { return [_activeAnnotation.type isEqualToString:@"Text"]; }
''' + seen + moved + r'''- (void)doKillPopup {}
''' + textline + ends + r'''''' + changed + r'''
// What -[MyPDFKitView setDocument:] does for the annotations before PDFKit shows another PDF.
- (void)setDocument:(PDFDocument *)document {
    PDFDocument *previousDocument = self.document;
''' + documentChange + r'''
    [super setDocument:document];
}
- (BOOL)validateUndoItem:(NSMenuItem *)anItem {
''' + menu + r'''
}
''' + tools + select + reflect + inside + down + drag + up + delete + font + color + arrows + thumb + streams + allowed + note + undo + keys + mode + r'''
@end

// The Colors and Fonts panels, as the senders of changeColor: and changeFont:.
@interface ColorSource : NSObject
@property(strong) NSColor *color;
@end
@implementation ColorSource
@end
@interface FontSource : NSObject
@property(strong) NSFont *font;
- (NSFont *)convertFont:(NSFont *)font;
@end
@implementation FontSource
- (NSFont *)convertFont:(NSFont *)font { return self.font; }
@end

// The end of an event: the history closes the group of what was done in it.
static void EndEvent(NSUndoManager *undo)
{
    [NSTimer scheduledTimerWithTimeInterval:0 repeats:NO block:^(NSTimer *timer) {}];
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    if (undo.groupingLevel != 0)
        Check(NO, @"the group of an event is closed at its end");
}

// One user action: one event of the application.
static void Act(NSUndoManager *undo, void (^action)(void))
{
    action();
    EndEvent(undo);
}

static NSEvent *Mouse(Probe *view, NSEventType type, NSPoint pagePoint, PDFPage *page)
{
    NSPoint point = [view convertPoint:[view convertPoint:pagePoint fromPage:page] toView:nil];
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0
                          windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}

static void Drag(Probe *view, PDFPage *page, NSPoint start, CGFloat dx, CGFloat dy)
{
    NSUndoManager *undo = view.myDocument.undo;
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, start, page)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + dx / 2, start.y + dy / 2), page)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + dx, start.y + dy), page)]; });
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, NSMakePoint(start.x + dx, start.y + dy), page)]; });
}

static NSEvent *Key(Probe *view, NSString *characters)
{
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:view.window.windowNumber
                             context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:0];
}

static NSString *Names(PDFPage *page)
{
    NSMutableArray *names = [NSMutableArray array];
    for (PDFAnnotation *a in page.annotations) [names addObject:[a.type isEqual:@"Popup"] ? @"popup" : (a.userName ?: @"?")];
    return [names componentsJoinedByString:@","];
}

static NSString *Title(Probe *view, BOOL redo)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:redo ? @selector(redo:) : @selector(undo:) keyEquivalent:@""];
    BOOL on = [view validateUndoItem:item];
    return on ? item.title : [@"off: " stringByAppendingString:item.title];
}

static void RunCase(NSString *name, BOOL split, BOOL editSecond, BOOL undoInOther)
{
    // The tools start with their own looks in each case.
    [SUD setObject:@{} forKey:TSAnnotationToolLooksKey];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 900) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    Probe *first = [[Probe alloc] initWithFrame:NSMakeRect(0, 450, 600, 450)];
    Probe *second = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 600, 450)];
    Owner *owner = [Owner new];
    owner.undo = [NSUndoManager new];
    owner.removed = [NSMutableArray array];
    owner.myPDFKitView = first;
    owner.myPDFKitView2 = split ? second : nil;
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
    }
    [first layoutDocumentView];
    [second layoutDocumentView];
    Probe *view = editSecond ? second : first;
    Probe *actor = (split && undoInOther) ? (editSecond ? first : second) : view;
    Probe *other = split ? (view == first ? second : first) : nil;
    NSUndoManager *undo = owner.undo;
    PDFPage *page = [document pageAtIndex:0];
    first->_editMode = YES; second->_editMode = YES;
#define C(ok, ...) Check(ok, [NSString stringWithFormat:@"%@: %@", name, [NSString stringWithFormat:__VA_ARGS__]])
#define SELECTS(part, a) ((part) != nil && (part)->_activeAnnotation == (a))
#define NONE_SELECTS(a) (first->_activeAnnotation != (a) && second->_activeAnnotation != (a))
    void (^Undo)(void) = ^{ [actor undo:nil]; EndEvent(undo); };
    void (^Redo)(void) = ^{ [actor redo:nil]; EndEvent(undo); };

    C(!TSAnnotationIsDirty(document) && [Title(actor, NO) hasPrefix:@"off"], @"at first nothing is unsaved and Undo is off (%@)", Title(actor, NO));

    // Add.
    Act(undo, ^{ [view textAnnotation:nil]; });
    PDFAnnotation *A = page.annotations.lastObject; A.userName = @"A";
    C([Title(actor, NO) isEqual:@"Undo Add Annotation"], @"after a tool, Edit says '%@'", Title(actor, NO));
    C(TSAnnotationIsDirty(document) && SELECTS(view, A), @"the new annotation is unsaved and selected");
    if (other) [other selectAnnotation:A];
    [owner.removed removeAllObjects];
    Undo();
    C(page.annotations.count == 0 && NONE_SELECTS(A), @"Undo takes the new annotation off its page, and no part selects it (%@)", Names(page));
    C([owner.removed containsObject:A], @"its text being edited is dropped");
    C(!TSAnnotationIsDirty(document), @"taken back to how they were, the annotations are saved");
    C([Title(actor, YES) isEqual:@"Redo Add Annotation"], @"after Undo, Edit says '%@'", Title(actor, YES));
    Redo();
    C([Names(page) isEqual:@"A"] && SELECTS(actor, A), @"Redo puts it back, selected in the part that redid (%@)", Names(page));
    C(!other || actor == other || !SELECTS(other, A), @"the other part does not select it");
    C(TSAnnotationIsDirty(document), @"after Redo it is unsaved again");

    Act(undo, ^{ [view deSelectAll]; [view btextAnnotation:nil]; });
    PDFAnnotation *B = page.annotations.lastObject; B.userName = @"B";
    NSRect lowered = B.bounds; lowered.origin.y -= 200; B.bounds = lowered;
    Act(undo, ^{ [view deSelectAll]; [view squareAnnotation:nil]; });
    PDFAnnotation *Q = page.annotations.lastObject; Q.userName = @"Q";
    NSRect raised = Q.bounds; raised.origin.y += 200; raised.origin.x -= 150; Q.bounds = raised;
    C([Names(page) isEqual:@"A,B,Q"], @"three annotations (%@)", Names(page));

    // Delete the lowest one.
    [view selectAnnotation:A];
    Act(undo, ^{ [view delete:nil]; });
    C([Names(page) isEqual:@"B,Q"] && [Title(actor, NO) isEqual:@"Undo Delete Annotation"], @"Delete takes it off; Edit says '%@'", Title(actor, NO));
    Undo();
    C([Names(page) isEqual:@"A,B,Q"] && SELECTS(actor, A), @"Undo of Delete puts it back in its place, selected (%@)", Names(page));
    if (other && other != actor) [other selectAnnotation:A];
    Redo();
    C([Names(page) isEqual:@"B,Q"] && NONE_SELECTS(A), @"Redo of Delete takes it off again, selected in no part (%@)", Names(page));
    Undo();
    C([Names(page) isEqual:@"A,B,Q"], @"and Undo puts it back again (%@)", Names(page));

    // Move.
    [view deSelectAll];
    NSRect was = B.bounds;
    B.modificationDate = [NSDate dateWithTimeIntervalSinceReferenceDate:1000];
    __block NSDate *told = nil;
    NSObject *token = [NSNotificationCenter.defaultCenter addObserverForName:TSAnnotationsDidChangeNotification object:document queue:nil
        usingBlock:^(NSNotification *n) { told = B.modificationDate; }];
    Drag(view, page, NSMakePoint(NSMidX(was), NSMidY(was)), 50, -40);
    [NSNotificationCenter.defaultCenter removeObserver:token];
    C(told != nil && fabs(told.timeIntervalSinceNow) < 60, @"the list is told of a drag after the annotation has its date (%@)", told);
    NSRect moved = B.bounds;
    C(!NSEqualRects(was, moved) && [Title(actor, NO) isEqual:@"Undo Move Annotation"], @"a drag moves it; Edit says '%@'", Title(actor, NO));
    [actor deSelectAll];
    Undo();
    C(NSEqualRects(B.bounds, was) && SELECTS(actor, B), @"Undo of Move puts it back (%@ -> %@), selected", NSStringFromRect(moved), NSStringFromRect(B.bounds));
    Redo();
    C(NSEqualRects(B.bounds, moved), @"Redo of Move moves it again");

    // Resize, at the corner.
    [view deSelectAll];
    NSRect square = Q.bounds;
    Drag(view, page, NSMakePoint(NSMaxX(square) - 2, NSMinY(square) + 4), 30, -20);
    NSRect sized = Q.bounds;
    C(!NSEqualSizes(square.size, sized.size) && [Title(actor, NO) isEqual:@"Undo Resize Annotation"], @"a drag at the corner resizes it (%@ -> %@); Edit says '%@'", NSStringFromRect(square), NSStringFromRect(sized), Title(actor, NO));
    Undo();
    C(NSEqualRects(Q.bounds, square), @"Undo of Resize gives it its size again (%@)", NSStringFromRect(Q.bounds));
    Redo();
    C(NSEqualRects(Q.bounds, sized), @"Redo of Resize");

    // Text, in the popover.
    NSString *text = B.contents;
    NSDate *longAgo = [NSDate dateWithTimeIntervalSinceReferenceDate:1000];
    B.modificationDate = longAgo;
    [view selectAnnotation:B];
    TSAnnotationTextPopover *pop = [TSAnnotationTextPopover new];
    NSView *anchor = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
    [pop showForAnnotation:B inView:view relativeToView:anchor];
    pop.textView.string = @"4444";
    Act(undo, ^{ [pop finishWithReason:TSAnnotationTextFinishCommit]; });
    C([B.contents isEqual:@"4444"] && [Title(actor, NO) isEqual:@"Undo Change Annotation Text"], @"the popover changes the text; Edit says '%@'", Title(actor, NO));
    C(fabs(B.modificationDate.timeIntervalSinceNow) < 60, @"and dates the annotation now (%@)", B.modificationDate);
    Undo();
    C([B.contents isEqual:text], @"Undo of the text gives the text again (%@)", B.contents);
    C([B.modificationDate isEqual:longAgo], @"Undo gives the date it had (%@)", B.modificationDate);
    Redo();
    C([B.contents isEqual:@"4444"], @"Redo of the text");
    C(fabs(B.modificationDate.timeIntervalSinceNow) < 60 && [B.userName isEqual:@"B"], @"a changed annotation is dated now, and its author stays (%@)", B.modificationDate);

    // Color: the steps of one drag in the Colors panel are one action.
    [view selectAnnotation:Q];
    NSColor *colorWas = Q.color;
    Q.modificationDate = nil;
    ColorSource *panel = [ColorSource new];
    for (NSColor *each in @[NSColor.redColor, NSColor.greenColor, NSColor.blueColor]) {
        panel.color = each;
        Act(undo, ^{ [view changeColor:(id)panel]; });
    }
    C([Q.color isEqual:NSColor.blueColor] && [Title(actor, NO) isEqual:@"Undo Change Annotation Color"], @"the Colors panel colors it; Edit says '%@'", Title(actor, NO));
    NSDate *dated = Q.modificationDate;
    Undo();
    C([Q.color isEqual:colorWas], @"one Undo gives the color it had before the panel (%@)", Q.color);
    C(Q.modificationDate == nil, @"an annotation without a date has none again (%@)", Q.modificationDate);
    Redo();
    C([Q.color isEqual:NSColor.blueColor], @"Redo gives the last color (%@)", Q.color);
    C([Q.modificationDate isEqual:dated], @"and its last date (%@, %@)", Q.modificationDate, dated);
    [view selectAnnotation:Q];
    panel.color = NSColor.yellowColor;
    Act(undo, ^{ [view changeColor:(id)panel]; });
    [NSThread sleepForTimeInterval:1.2];
    panel.color = NSColor.orangeColor;
    Act(undo, ^{ [view changeColor:(id)panel]; });
    Undo();
    C([Q.color isEqual:NSColor.yellowColor], @"a color chosen later is an action of its own (%@)", Q.color);
    Undo();
    C([Q.color isEqual:NSColor.blueColor], @"and the one before it is undone next (%@)", Q.color);

    // Font.
    [view selectAnnotation:A];
    NSFont *fontWas = A.font;
    FontSource *fonts = [FontSource new];
    fonts.font = [NSFont fontWithName:@"Courier" size:31] ?: [NSFont userFixedPitchFontOfSize:31];
    Act(undo, ^{ [view changeFont:(id)fonts]; });
    C([A.font.fontName isEqual:fonts.font.fontName] && [Title(actor, NO) isEqual:@"Undo Change Annotation Font"], @"the Fonts panel changes the font; Edit says '%@'", Title(actor, NO));
    Undo();
    C([A.font isEqual:fontWas], @"Undo of the font (%@)", A.font);
    Redo();
    C(A.font.pointSize == 31, @"Redo of the font (%@)", A.font);
    NSString *toolOfA = [[view annotationToolMemory] toolOfAnnotation:A];
    C([[SUD dictionaryForKey:TSAnnotationToolLooksKey][toolOfA][@"fontSize"] isEqual:@31], @"the font is that of the next one (%@)", [SUD dictionaryForKey:TSAnnotationToolLooksKey]);

    // Saved, unsaved and "Don't Save".
    TSAnnotationNoteFullSave(document, TSAnnotationEditGeneration(document));
    C(!TSAnnotationIsDirty(document), @"saved");
    Undo();
    C(TSAnnotationIsDirty(document), @"Undo after saving: unsaved");
    Redo();
    C(!TSAnnotationIsDirty(document), @"Redo back to how they were saved: saved");
    Undo();
    TSAnnotationApproveDiscard(document, TSAnnotationTokenClose);
    C(TSAnnotationMayDiscard(document, TSAnnotationTokenClose), @"Don't Save lets the PDF be discarded");
    Undo();
    C(TSAnnotationIsDirty(document) && !TSAnnotationMayDiscard(document, TSAnnotationTokenClose), @"after an Undo, Don't Save given before no longer holds");
    Redo(); Redo();
    C(!TSAnnotationIsDirty(document), @"redone back to how they were saved: saved");

    // While typesetting may replace the PDF.
    TSAnnotationLockEditing(document, 77);
    NSString *names = Names(page);
    NSRect bounds = B.bounds;
    beeps = 0;
    C([Title(actor, NO) hasPrefix:@"off"] && [Title(actor, YES) hasPrefix:@"off"] == !undo.canRedo, @"while locked, Undo of an annotation is off (%@)", Title(actor, NO));
    Undo();
    C([Names(page) isEqual:names] && NSEqualRects(B.bounds, bounds) && A.font.pointSize == 31 && beeps == 1, @"while locked, Undo changes nothing (%d beeps)", beeps);
    __block int turned = 0;
    Act(undo, ^{ [undo registerUndoWithTarget:owner handler:^(id target) { turned++; }]; [undo setActionName:@"Rotate"]; });
    C([Title(actor, NO) isEqual:@"Undo Rotate"], @"while locked, Undo of a page turn is on (%@)", Title(actor, NO));
    Undo();
    C(turned == 1, @"and it is undone");
    TSAnnotationUnlockEditing(document, 77);
    C([Title(actor, NO) isEqual:@"Undo Change Annotation Font"], @"unlocked, Undo of the annotations is on again (%@)", Title(actor, NO));

    // Notes.
    [view deSelectAll];
    Act(undo, ^{ [view popupAnnotation:nil]; });
    PDFAnnotation *N = page.annotations.lastObject; N.userName = @"N";
    NSString *withNote = Names(page);
    C([N.type isEqual:@"Text"] && ![withNote containsString:@"popup"], @"a new note, without its popup on the page (%@)", withNote);
    Undo();
    C([Names(page) isEqual:@"A,B,Q"], @"Undo of the note (%@)", Names(page));
    Redo();
    C([Names(page) isEqual:withNote], @"Redo of the note, still without its popup (%@)", Names(page));
    PDFAnnotation *R = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(400, 100, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
    R.userName = @"R";
    PDFAnnotation *popup = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(430, 100, 120, 60) forType:PDFAnnotationSubtypePopup withProperties:nil];
    R.popup = popup;
    PDFAnnotation *top = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20, 20, 30, 30) forType:PDFAnnotationSubtypeSquare withProperties:nil];
    top.userName = @"top";
    [page addAnnotation:R];
    if ([page.annotations indexOfObjectIdenticalTo:popup] == NSNotFound) [page addAnnotation:popup];
    [page addAnnotation:top];
    NSString *read = Names(page);
    [view selectAnnotation:R];
    Act(undo, ^{ [view delete:nil]; });
    C(![Names(page) containsString:@"R"] && ![Names(page) containsString:@"popup"], @"deleting a note read with its popup takes both off (%@)", Names(page));
    Undo();
    C([Names(page) isEqual:read], @"Undo puts the note and its popup back in their places (%@, was %@)", Names(page), read);
    Redo();
    Undo();
    C([Names(page) isEqual:read], @"again after Redo and Undo (%@)", Names(page));

    // Remove Image Streams: what came before cannot be undone.
    Act(undo, ^{ [undo registerUndoWithTarget:owner handler:^(id target) { turned++; }]; [undo setActionName:@"Rotate"]; });
    [view deSelectAll];
    Drag(view, page, NSMakePoint(NSMidX(B.bounds), NSMidY(B.bounds)), 10, 10);
    C([Title(actor, NO) isEqual:@"Undo Move Annotation"], @"before Remove Image Streams, Edit says '%@'", Title(actor, NO));
    Act(undo, ^{ [view removeStreams:nil]; });
    C([Title(actor, NO) isEqual:@"Undo Rotate"], @"after Remove Image Streams the annotations leave the history, the page turn stays (%@)", Title(actor, NO));

    // Another PDF.
    Act(undo, ^{ [view deSelectAll]; [view squareAnnotation:nil]; });
    C([Title(actor, NO) isEqual:@"Undo Add Annotation"], @"a new annotation after Remove Image Streams can be undone");
    PDFDocument *next = [PDFDocument new];
    [next insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
    first.document = next;
    if (split) {
        C([Title(actor, NO) isEqual:@"Undo Add Annotation"], @"while one part still shows the PDF, its annotations stay in the history (%@)", Title(actor, NO));
        second.document = next;
    }
    C([Title(actor, NO) isEqual:@"Undo Rotate"], @"once no part shows the PDF, its annotations leave the history (%@)", Title(actor, NO));
    NSUInteger count = page.annotations.count;
    Undo();
    C(turned == 2 && page.annotations.count == count, @"Undo then turns the page back and leaves the old PDF alone");

    // On the new PDF: a text annotation without a background.
    PDFPage *fresh = [next pageAtIndex:0];
    Act(undo, ^{ [view deSelectAll]; [view textAnnotation:nil]; });
    PDFAnnotation *T = fresh.annotations.lastObject;
    T.bounds = NSMakeRect(200, 300, 100, 25);
    NSColor *none = T.color;
    TSAnnotationNoteFullSave(next, TSAnnotationEditGeneration(next));
    [view selectAnnotation:T];
    panel.color = NSColor.blueColor;
    Act(undo, ^{ [view changeColor:(id)panel]; });
    C(T.color.alphaComponent > 0 && TSAnnotationIsDirty(next), @"a text annotation without a background gets one (%@)", T.color);
    Undo();
    C((T.color == nil || T.color.alphaComponent == 0) && !TSAnnotationIsDirty(next), @"Undo takes the background away again (%@, was %@), and it is saved", T.color, none);
    Redo();
    C(T.color.alphaComponent > 0 && TSAnnotationIsDirty(next), @"Redo gives it the background again (%@)", T.color);
    Undo();

    // One read from a PDF is of the tool it looks like before its color changes.
    PDFAnnotation *found = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20, 20, 60, 20) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
    found.color = NSColor.clearColor;
    [fresh addAnnotation:found];
    [SUD setObject:@{} forKey:TSAnnotationToolLooksKey];
    [view selectAnnotation:found];
    panel.color = NSColor.greenColor;
    Act(undo, ^{ [view changeColor:(id)panel]; });
    NSDictionary *looks = [SUD dictionaryForKey:TSAnnotationToolLooksKey];
    C(looks[TSAnnotationToolText][@"color"] != nil && looks[TSAnnotationToolBorderedText] == nil, @"the background is that of the Text tool (%@)", looks);
    Undo();
    [fresh removeAnnotation:found];
    [SUD setObject:@{} forKey:TSAnnotationToolLooksKey];
    TSAnnotationNoteFullSave(next, TSAnnotationEditGeneration(next));

    // Undo while an annotation is dragged waits for the drag to end.
    [view deSelectAll];
    NSRect tWas = T.bounds;
    NSPoint grab = NSMakePoint(NSMidX(tWas), NSMidY(tWas));
    NSPoint away = NSMakePoint(grab.x + 40, grab.y - 30);
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grab, fresh)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, away, fresh)]; });
    NSString *during = Title(actor, NO);
    beeps = 0;
    Undo();
    C([during hasPrefix:@"off"] && beeps == 1 && !NSEqualRects(T.bounds, tWas) && TSAnnotationIsDirty(next),
      @"while an annotation is dragged, Undo is off and changes nothing (%@, %d beeps)", during, beeps);
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, away, fresh)]; });
    C([Title(actor, NO) isEqual:@"Undo Move Annotation"], @"once the drag ends, Edit says '%@'", Title(actor, NO));
    Undo();
    C(NSEqualRects(T.bounds, tWas) && !TSAnnotationIsDirty(next), @"Undo then puts it back, saved (%@)", NSStringFromRect(T.bounds));

    // A drag back to where it started changes nothing.
    NSString *undoTitle = Title(actor, NO);
    [view deSelectAll];
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grab, fresh)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, away, fresh)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, grab, fresh)]; });
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, grab, fresh)]; });
    C(NSEqualRects(T.bounds, tWas) && !TSAnnotationIsDirty(next) && [Title(actor, NO) isEqual:undoTitle],
      @"a drag back to its start leaves it saved and adds no action (%@, %@)", NSStringFromRect(T.bounds), Title(actor, NO));

    // A double click opens the text.
    {
        int (^Opens)(PDFAnnotation *, NSInteger, CGFloat) = ^int(PDFAnnotation *annotation, NSInteger count, CGFloat dx) {
            NSPoint at = NSMakePoint(NSMidX(annotation.bounds), NSMidY(annotation.bounds)), to = NSMakePoint(at.x + dx, at.y);
            int before = owner.edits;
            for (NSInteger each = 1; each <= count; each++) {
                NSEvent *(^press)(NSEventType, NSPoint) = ^NSEvent *(NSEventType type, NSPoint point) {
                    NSPoint place = [view convertPoint:[view convertPoint:point fromPage:fresh] toView:nil];
                    return [NSEvent mouseEventWithType:type location:place modifierFlags:0 timestamp:0 windowNumber:view.window.windowNumber
                                               context:nil eventNumber:0 clickCount:each pressure:1];
                };
                Act(undo, ^{ [view annotationMouseDown:press(NSEventTypeLeftMouseDown, at)]; });
                if (dx != 0 && each == count) Act(undo, ^{ [view annotationMouseDragged:press(NSEventTypeLeftMouseDragged, to)]; });
                Act(undo, ^{ [view annotationMouseUp:press(NSEventTypeLeftMouseUp, to)]; });
            }
            C(view->_activeAnnotation == annotation, @"the clicks select the %@", annotation.type);
            return owner.edits - before;
        };
        NSMutableArray<PDFAnnotation *> *added = [NSMutableArray array];
        PDFAnnotation *(^Put)(PDFAnnotationSubtype, NSString *) = ^PDFAnnotation *(PDFAnnotationSubtype type, NSString *text) {
            PDFAnnotation *annotation = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(400, 60 + 50 * added.count, 60, 24) forType:type withProperties:nil];
            annotation.contents = text;
            [fresh addAnnotation:annotation];
            [added addObject:annotation];
            return annotation;
        };
        PDFAnnotation *text = Put(PDFAnnotationSubtypeFreeText, @"text");
        C(Opens(text, 1, 0) == 0, @"a single click does not open the text");
        C(Opens(text, 2, 0) == 1, @"a double click opens the text");
        C(Opens(text, 3, 0) == 1, @"a third click does not open or close it again");
        C(Opens(Put(PDFAnnotationSubtypeText, @"note"), 2, 0) == 1, @"a double click opens a note");
        C(Opens(Put(PDFAnnotationSubtypeHighlight, @"comment"), 2, 0) == 1, @"a double click opens the comment of a highlight");
        C(Opens(Put(PDFAnnotationSubtypeHighlight, nil), 2, 0) == 0, @"a highlight without a comment has no text to open");
        C(Opens(Put(PDFAnnotationSubtypeSquare, @"square"), 2, 0) == 0, @"a square has no text to open");
        C(!TSAnnotationIsDirty(next), @"the clicks leave the PDF saved");
        C(Opens(text, 2, 20) == 0, @"a double click that moves the annotation does not open the text");
        Undo();
        for (PDFAnnotation *annotation in added) [fresh removeAnnotation:annotation];
        [view deSelectAll];
        C(!TSAnnotationIsDirty(next), @"Undo puts it back, saved");
    }

    // An arrow pointing to the left keeps its ends when its color is undone.
    __block PDFAnnotation *arrow = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(80, 100, 100, 50) forType:PDFAnnotationSubtypeLine withProperties:nil];
    arrow.startPoint = NSMakePoint(100, 0); arrow.endPoint = NSMakePoint(0, 50);
    arrow.color = arrow.interiorColor = NSColor.purpleColor;
    [fresh addAnnotation:arrow];
    [view selectAnnotation:arrow];
    NSPoint (^End)(BOOL) = ^NSPoint(BOOL start) { NSPoint p = start ? arrow.startPoint : arrow.endPoint; return NSMakePoint(arrow.bounds.origin.x + p.x, arrow.bounds.origin.y + p.y); };
    NSPoint from = End(YES), to = End(NO);
    BOOL (^Red)(NSColor *) = ^BOOL(NSColor *c) { c = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; return c.redComponent > 0.9 && c.blueComponent < 0.1; };
    TSAnnotationNoteFullSave(next, TSAnnotationEditGeneration(next));
    panel.color = NSColor.redColor;
    Act(undo, ^{ [view changeColor:(id)panel]; });
    Undo();
    C(NSEqualPoints(End(YES), from) && NSEqualPoints(End(NO), to) && !TSAnnotationIsDirty(next),
      @"Undo of an arrow's color leaves its ends (%@ -> %@, was %@ -> %@), saved", NSStringFromPoint(End(YES)), NSStringFromPoint(End(NO)), NSStringFromPoint(from), NSStringFromPoint(to));
    C(!Red(arrow.color) && [arrow.interiorColor isEqual:arrow.color], @"Undo gives the filled head its color back as well");
    Redo();
    C(NSEqualPoints(End(YES), from) && NSEqualPoints(End(NO), to), @"Redo too");
    C(Red(arrow.color) && Red(arrow.interiorColor), @"Redo colors the head as well");

    // Either end of an arrow is dragged, whatever way it points; the other end stays.
    [view deSelectAll]; [fresh removeAnnotation:arrow];
    NSPoint tails[] = {{200, 300}, {300, 300}, {300, 360}, {200, 360}}, tips[] = {{300, 360}, {200, 360}, {200, 300}, {300, 300}};
    #define NEAR(a, b) (hypot((a).x - (b).x, (a).y - (b).y) < 1.01)
    for (int way = 0; way < 4; way++) for (int start = 0; start < 2; start++) for (int again = 0; again < 2; again++) {
        // In a PDF the bounds are never negative, and those of other applications have room around the line.
        CGFloat room = way == 1 ? 12 : 0;
        arrow = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200 - room, 300 - room, 100 + 2 * room, 60 + 2 * room) forType:PDFAnnotationSubtypeLine withProperties:nil];
        arrow.startPoint = NSMakePoint(tails[way].x - 200 + room, tails[way].y - 300 + room);
        arrow.endPoint = NSMakePoint(tips[way].x - 200 + room, tips[way].y - 300 + room);
        [fresh addAnnotation:arrow];
        NSString *what = [NSString stringWithFormat:@"arrow %d, its %@, %@", way, start ? @"start" : @"head", again ? @"selected before" : @"not selected"];
        // An arrow selected before is taken also just outside its frame, another one inside.
        CGFloat out = again ? 4 : -4;
        if (again) {
            [view selectAnnotation:arrow];
            C(NEAR(End(YES), tails[way]) && NEAR(End(NO), tips[way]), @"%@: selecting it moves nothing (%@, %@)", what, NSStringFromPoint(End(YES)), NSStringFromPoint(End(NO)));
        }
        NSPoint held = start ? tails[way] : tips[way], other = start ? tips[way] : tails[way];
        NSPoint grab = NSMakePoint(held.x + (held.x > 250 ? out : -out), held.y + (held.y > 330 ? out : -out));
        Drag(view, fresh, grab, -30, 20);
        NSPoint want = NSMakePoint(held.x - 30, held.y + 20);
        C(NEAR(End(start), want) && NEAR(End(!start), other), @"%@: dragged to %@, the other end at %@ (expected %@, %@)", what,
          NSStringFromPoint(End(start)), NSStringFromPoint(End(!start)), NSStringFromPoint(want), NSStringFromPoint(other));
        Undo();
        C(NEAR(End(YES), tails[way]) && NEAR(End(NO), tips[way]), @"%@: Undo puts it back (%@, %@)", what, NSStringFromPoint(End(YES)), NSStringFromPoint(End(NO)));
        Redo();
        C(NEAR(End(start), want) && NEAR(End(!start), other), @"%@: Redo drags it again", what);
        [view deSelectAll]; [fresh removeAnnotation:arrow];
        if (start || again) continue;
        // Held in the middle, the arrow moves as it is.
        arrow = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200, 300, 100, 60) forType:PDFAnnotationSubtypeLine withProperties:nil];
        arrow.startPoint = NSMakePoint(tails[way].x - 200, tails[way].y - 300); arrow.endPoint = NSMakePoint(tips[way].x - 200, tips[way].y - 300);
        [fresh addAnnotation:arrow];
        Drag(view, fresh, NSMakePoint(250, 330), 14, -10);
        C(NEAR(End(YES), NSMakePoint(tails[way].x + 14, tails[way].y - 10)) && NEAR(End(NO), NSMakePoint(tips[way].x + 14, tips[way].y - 10)),
          @"arrow %d held in the middle moves with the mouse (%@, %@)", way, NSStringFromPoint(End(YES)), NSStringFromPoint(End(NO)));
        [view deSelectAll]; [fresh removeAnnotation:arrow];
    }
    // The two ends of a short arrow are told apart.
    arrow = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200, 300, 10, 0) forType:PDFAnnotationSubtypeLine withProperties:nil];
    arrow.startPoint = NSZeroPoint; arrow.endPoint = NSMakePoint(10, 0);
    [fresh addAnnotation:arrow]; [view selectAnnotation:arrow];
    Drag(view, fresh, NSMakePoint(202, 301), -40, 0);
    C(NEAR(End(YES), NSMakePoint(160, 300)) && NEAR(End(NO), NSMakePoint(210, 300)), @"the start of a short, level arrow (%@, %@)", NSStringFromPoint(End(YES)), NSStringFromPoint(End(NO)));
    [view deSelectAll]; [fresh removeAnnotation:arrow];

    // Something else during a drag: the drag so far is one action, before it.
    __block int rotated = 0;
    PDFAnnotation *D = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200, 300, 100, 30) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
    PDFAnnotation *E = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(350, 450, 100, 30) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
    D.contents = @"before"; E.contents = @"before";
    void (^Fresh)(void) = ^{
        [first deSelectAll]; [second deSelectAll];
        for (PDFAnnotation *each in [fresh.annotations copy]) [fresh removeAnnotation:each];
        D.bounds = NSMakeRect(200, 300, 100, 30); E.bounds = NSMakeRect(350, 450, 100, 30);
        D.contents = @"before"; E.contents = @"before";
        [fresh addAnnotation:D]; [fresh addAnnotation:E];
        [undo removeAllActions];
        rotated = 0;
        Act(undo, ^{ [undo registerUndoWithTarget:owner handler:^(id target) { rotated++; }]; [undo setActionName:@"Rotate"]; });
        TSAnnotationNoteEdit(next);
        TSAnnotationNoteFullSave(next, TSAnnotationEditGeneration(next));
    };
    NSPoint grabD = NSMakePoint(220, 315), awayD = NSMakePoint(240, 315), fartherD = NSMakePoint(280, 345);
    NSRect dMoved = NSMakeRect(220, 300, 100, 30);

    // Tab during the drag: the next annotation is selected and nothing else moves.
    Fresh();
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, fresh)]; });
    Act(undo, ^{ [view annotationKeyDown:Key(view, @"\t")]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, fartherD, fresh)]; });
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, fartherD, fresh)]; });
    C(SELECTS(view, E) && NSEqualRects(E.bounds, NSMakeRect(350, 450, 100, 30)) && NSEqualRects(D.bounds, dMoved),
      @"Tab during a drag selects the next annotation, which does not move; the first one moved until then (D %@, E %@)", NSStringFromRect(D.bounds), NSStringFromRect(E.bounds));
    C(TSAnnotationIsDirty(next) && [Title(actor, NO) isEqual:@"Undo Move Annotation"], @"after Tab during a drag: unsaved, Edit says '%@'", Title(actor, NO));
    Undo();
    C(NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(next) && [Title(actor, NO) isEqual:@"Undo Rotate"],
      @"Undo puts it back, saved (%@, %@)", NSStringFromRect(D.bounds), Title(actor, NO));

    // Delete during the drag: Undo puts it back where the drag took it, Undo again where it was.
    Fresh();
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, fresh)]; });
    Act(undo, ^{ [view annotationKeyDown:Key(view, [NSString stringWithFormat:@"%C", (unichar)NSDeleteCharacter])]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, fartherD, fresh)]; });
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, fartherD, fresh)]; });
    C([fresh.annotations indexOfObjectIdenticalTo:D] == NSNotFound && [Title(actor, NO) isEqual:@"Undo Delete Annotation"],
      @"Delete during a drag takes it off; Edit says '%@'", Title(actor, NO));
    // The key press is one event: the drag and the deletion are undone together.
    Undo();
    C([fresh.annotations indexOfObjectIdenticalTo:D] != NSNotFound && NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(next)
      && [Title(actor, NO) isEqual:@"Undo Rotate"], @"Undo puts it back where it was before the drag, saved (%@); Edit says '%@'", NSStringFromRect(D.bounds), Title(actor, NO));
    Redo();
    C([fresh.annotations indexOfObjectIdenticalTo:D] == NSNotFound, @"Redo takes it off again");
    Undo();
    C(NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(next), @"and Undo puts it back where it was (%@)", NSStringFromRect(D.bounds));

    // Undo while text is written: the text goes in first, and Undo takes that back.
    Fresh();
    [view selectAnnotation:E];
    owner.writing = [TSAnnotationTextPopover new];
    [owner.writing showForAnnotation:E inView:view relativeToView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)]];
    owner.writing.textView.string = @"half written";
    Undo();
    C(!owner.writing.shown && [E.contents isEqual:@"before"] && !TSAnnotationIsDirty(next), @"Undo while writing takes back the text (%@)", E.contents);
    Redo();
    C([E.contents isEqual:@"half written"], @"and Redo puts it in (%@)", E.contents);
    // Open with nothing typed: the window shows what Undo brought back, and gives it as the text to go on from.
    [view selectAnnotation:E];
    [owner.writing showForAnnotation:E inView:view relativeToView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)]];
    Undo();
    C(owner.writing.shown && [E.contents isEqual:@"before"] && [owner.writing.textView.string isEqual:@"before"], @"an open window follows Undo (%@)", owner.writing.textView.string);
    Redo();
    C([owner.writing.textView.string isEqual:@"half written"], @"and Redo (%@)", owner.writing.textView.string);
    [owner.writing finishWithReason:TSAnnotationTextFinishDiscard];
    // Deleted while its text is written: Undo brings it back with the text.
    Fresh();
    [view selectAnnotation:E];
    [owner.writing showForAnnotation:E inView:view relativeToView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)]];
    owner.writing.textView.string = @"deleted while written";
    Act(undo, ^{ [view delete:nil]; });
    C([fresh.annotations indexOfObjectIdenticalTo:E] == NSNotFound, @"Delete while writing takes the annotation off");
    Undo();
    C([fresh.annotations indexOfObjectIdenticalTo:E] != NSNotFound && [E.contents isEqual:@"deleted while written"], @"and Undo brings it back with the text (%@)", E.contents);
    owner.writing = nil;

    // Another annotation is dragged while text is written: the text is an action of its own after it.
    for (int moveIt = 0; moveIt < 2; moveIt++) {
        Fresh();
        [view selectAnnotation:E];
        TSAnnotationTextPopover *outside = [TSAnnotationTextPopover new];
        [outside showForAnnotation:E inView:view relativeToView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)]];
        outside.textView.string = @"edited";
        NSPoint end = moveIt ? awayD : grabD;
        Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
        Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, fresh)]; });
        Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, end, fresh)]; });
        Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, end, fresh)]; });
        C(outside.shown && [E.contents isEqual:@"before"], @"%s: the text is still being written (%@)", moveIt ? "moved" : "dragged back", E.contents);
        Act(undo, ^{ [outside finishWithReason:TSAnnotationTextFinishCommit]; });
        C([E.contents isEqual:@"edited"] && TSAnnotationIsDirty(next), @"%s: the text goes into its own annotation, unsaved (%@)", moveIt ? "moved" : "dragged back", E.contents);
        C([Title(actor, NO) isEqual:@"Undo Change Annotation Text"], @"%s: then Edit says '%@'", moveIt ? "moved" : "dragged back", Title(actor, NO));
        Undo();
        C([E.contents isEqual:@"before"] && TSAnnotationIsDirty(next) == (moveIt == 1), @"%s: Undo of the text (%@)", moveIt ? "moved" : "dragged back", E.contents);
        if (moveIt) {
            Undo();
            C(NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(next),
              @"Undo of the move before the text: back in place, saved again (%@)", NSStringFromRect(D.bounds));
        }
    }

    // Edit mode ends during the drag (Close Window with the keyboard): the drag so far is one action, Undo works.
    Fresh();
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, fresh)]; });
    Act(undo, ^{ [first applyAnnotationEditMode:NO]; [second applyAnnotationEditMode:NO]; });
    C(![view annotationDragUnderway] && [Title(actor, NO) isEqual:@"Undo Move Annotation"], @"out of edit mode during a drag, Edit says '%@'", Title(actor, NO));
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, fartherD, fresh)]; });
    C(NSEqualRects(D.bounds, dMoved) && [Title(actor, NO) isEqual:@"Undo Move Annotation"], @"the mouse going up then changes nothing (%@, %@)", NSStringFromRect(D.bounds), Title(actor, NO));
    Undo();
    C(NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(next), @"Undo puts it back, saved");
    Undo();
    C(rotated == 1, @"and Undo of a page turn follows (%d)", rotated);
    // Edit mode on and off leaves the pages where they are, also on the first page (#123).
    jumps = 0;
    [first applyAnnotationEditMode:YES]; [first applyAnnotationEditMode:NO];
    C(jumps == 0, @"edit mode does not scroll the Preview (%d)", jumps);
    first->_editMode = YES; second->_editMode = YES;

    // A drag left over from a PDF that is no longer shown does not stop Undo.
    Fresh();
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
    [fresh removeAnnotation:D];
    C(![view annotationDragUnderway], @"a drag of an annotation no longer on a page of the PDF does not wait");
    view->_mouseDownInAnnotation = NO; view->_dragLook = nil;

    // Remove Image Streams during a drag: the drag leaves no empty action behind.
    Fresh();
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, fresh)]; [view removeStreams:nil]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, fartherD, fresh)]; });
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, fartherD, fresh)]; });
    C(NSEqualRects(D.bounds, dMoved) && [Title(actor, NO) isEqual:@"Undo Rotate"], @"Remove Image Streams during a drag: the rest of the drag moves nothing, Edit says '%@'", Title(actor, NO));
    Undo();
    C(rotated == 1, @"and the first Undo turns the page back (%d)", rotated);

    // The PDF is replaced while the mouse is down on an annotation: the rest of the drag changes nothing.
    Fresh();
    PDFDocument *replaced = [PDFDocument new];
    [replaced insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
    first.document = replaced;
    if (split) second.document = replaced;
    C(!SELECTS(first, D) && !SELECTS(second, D) && ![view annotationDragUnderway], @"a new PDF: nothing of the old one is selected or dragged");
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, [replaced pageAtIndex:0])]; });
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, awayD, [replaced pageAtIndex:0])]; });
    C(NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(replaced) && [Title(actor, NO) isEqual:@"Undo Rotate"],
      @"after the PDF is replaced the drag moves nothing and the new PDF stays unchanged (%@, %@)", NSStringFromRect(D.bounds), Title(actor, NO));
    first.document = next;
    if (split) second.document = next;

    // An annotation that went to the page of another PDF while it is dragged is not moved any more.
    Fresh();
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
    [fresh removeAnnotation:D];
    [[replaced pageAtIndex:0] addAnnotation:D];
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, fresh)]; });
    C(NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(next) && !TSAnnotationIsDirty(replaced),
      @"an annotation of another PDF is not dragged (%@)", NSStringFromRect(D.bounds));
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, awayD, fresh)]; });
    [[replaced pageAtIndex:0] removeAnnotation:D];

    // The part where an annotation is dragged goes away (the split is undone): the drag so far is one action.
    if (split) {
        Fresh();
        Act(undo, ^{ [view deSelectAll]; [view squareAnnotation:nil]; });
        TSAnnotationNoteFullSave(next, TSAnnotationEditGeneration(next));
        Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grabD, fresh)]; });
        Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, awayD, fresh)]; });
        Probe *stays = view == first ? second : first;
        Act(undo, ^{ [view removeFromSuperview]; view.document = nil; owner.myPDFKitView = stays; owner.myPDFKitView2 = nil; });
        Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, fartherD, fresh)]; });
        C(NSEqualRects(D.bounds, dMoved) && TSAnnotationIsDirty(next) && [Title(stays, NO) isEqual:@"Undo Move Annotation"],
          @"the split undone during a drag: the move is unsaved and can be undone (%@, %@)", NSStringFromRect(D.bounds), Title(stays, NO));
        [stays undo:nil]; EndEvent(undo);
        C(NSEqualRects(D.bounds, NSMakeRect(200, 300, 100, 30)) && !TSAnnotationIsDirty(next), @"Undo puts it back, saved (%@)", NSStringFromRect(D.bounds));
    }

    // A note with an open popup, as other apps write it: the popup goes with its note, also when it is
    // saved, and no part keeps the popup selected.
    {
        // The folder of the test (NSTemporaryDirectory() does not follow TMPDIR).
        NSString *folder = @(getenv("TMPDIR"));
        PDFDocument *memo = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"note-open-popup.pdf"]]];
        PDFPage *memoPage = [memo pageAtIndex:0];
        PDFAnnotation *memoNote = nil, *memoPopup = nil;
        for (PDFAnnotation *a in memoPage.annotations) {
            if ([a.type isEqual:@"Text"]) memoNote = a;
            if ([a.type isEqual:@"Popup"]) memoPopup = a;
        }
        first.document = memo;
        if (split) second.document = memo;
        [first layoutDocumentView];
        [second layoutDocumentView];
        C(memoPage.annotations.count == 2 && memoNote.popup == memoPopup && memoPopup.isOpen, @"a note with an open popup is read");
        TSAnnotationNoteFullSave(memo, TSAnnotationEditGeneration(memo));
        NSArray *memoOrder = [memoPage.annotations copy];
        NSString *deleteKey = [NSString stringWithFormat:@"%C", (unichar)NSDeleteCharacter];
        void (^Click)(Probe *, NSPoint) = ^(Probe *part, NSPoint at) {
            Act(undo, ^{ [part annotationMouseDown:Mouse(part, NSEventTypeLeftMouseDown, at, memoPage)]; });
            Act(undo, ^{ [part annotationMouseUp:Mouse(part, NSEventTypeLeftMouseUp, at, memoPage)]; });
        };
        static int saves = 0;
        NSUInteger (^SavedCount)(BOOL *) = ^NSUInteger(BOOL *open) {
            NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"saved-%d.pdf", saves++]];
            if (!TSAnnotationWriteAllPages(memo, [NSURL fileURLWithPath:path], nil))
                return NSNotFound;
            PDFPage *read = [[[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]] pageAtIndex:0];
            if (open) for (PDFAnnotation *a in read.annotations) if ([a.type isEqual:@"Popup"]) *open = a.isOpen;
            return read.annotations.count;
        };
        if (split)
            Click(other, NSMakePoint(450, 450));
        C(!split || SELECTS(other, memoPopup), @"the other part selects the open popup");
        Click(view, NSMakePoint(312, 552));
        C(SELECTS(view, memoNote), @"a click selects the note");
        Act(undo, ^{ [view annotationKeyDown:Key(view, deleteKey)]; });
        C(memoPage.annotations.count == 0 && NONE_SELECTS(memoNote) && NONE_SELECTS(memoPopup),
          @"Delete takes off the note and its popup, and no part keeps either selected (%lu)", (unsigned long)memoPage.annotations.count);
        NSUInteger count = SavedCount(NULL);
        C(count == 0, @"saved after Delete, neither the note nor its popup is in the PDF (%lu)", (unsigned long)count);
        Undo();
        C([memoPage.annotations isEqual:memoOrder] && memoNote.popup == memoPopup && memoPopup.isOpen, @"Undo puts the note and its open popup back");
        BOOL open = NO;
        count = SavedCount(&open);
        C(count == 2 && open, @"saved after Undo, both are in the PDF and the popup is open (%lu, %d)", (unsigned long)count, open);
        if (split)
            Click(other, NSMakePoint(450, 450));
        C(!split || SELECTS(other, memoPopup), @"the other part selects the popup again");
        Redo();
        C(memoPage.annotations.count == 0 && NONE_SELECTS(memoNote) && NONE_SELECTS(memoPopup), @"Redo takes both off, and no part keeps either selected");
        count = SavedCount(NULL);
        C(count == 0, @"saved after Redo, neither is in the PDF (%lu)", (unsigned long)count);
        C(!TSAnnotationIsDirty(memo), @"saved");
        // A part still marking the popup (as before this was fixed) neither keeps it on a click on the
        // empty page nor deletes it again.
        NSUInteger contentBefore = TSAnnotationContent(memo), generationBefore = TSAnnotationEditGeneration(memo);
        NSString *undoBefore = Title(actor, NO);
        view->_activeAnnotation = memoPopup;
        Click(view, NSMakePoint(450, 450));
        C(!SELECTS(view, memoPopup), @"a click on the empty page leaves nothing selected");
        view->_activeAnnotation = memoPopup;
        Act(undo, ^{ [view annotationKeyDown:Key(view, deleteKey)]; });
        C(!SELECTS(view, memoPopup) && !TSAnnotationIsDirty(memo) && TSAnnotationContent(memo) == contentBefore
          && TSAnnotationEditGeneration(memo) == generationBefore && [Title(actor, NO) isEqual:undoBefore],
          @"Delete of a popup no longer on its page changes nothing (%@)", Title(actor, NO));
        Undo();
        C([memoPage.annotations isEqual:memoOrder], @"Undo still puts the note back");
        // PDFKit takes the popup off with its note and leaves its page set: a part marking it deletes
        // nothing.
        [memoPage removeAnnotation:memoNote];
        C(memoPage.annotations.count == 0 && memoPopup.page == memoPage, @"(the popup taken off with its note keeps its page)");
        contentBefore = TSAnnotationContent(memo);
        generationBefore = TSAnnotationEditGeneration(memo);
        undoBefore = Title(actor, NO);
        view->_activeAnnotation = memoPopup;
        Act(undo, ^{ [view annotationKeyDown:Key(view, deleteKey)]; });
        C(!SELECTS(view, memoPopup) && TSAnnotationContent(memo) == contentBefore && TSAnnotationEditGeneration(memo) == generationBefore
          && [Title(actor, NO) isEqual:undoBefore], @"Delete of a popup taken off with its note changes nothing (%@)", Title(actor, NO));
    }

    [window close];
}

// Annotations added and deleted again leave the PDF as it was; marks of several lines; no background (#123).
static void RunAdditions(NSString *name, BOOL split)
{
    [SUD setObject:@{} forKey:TSAnnotationToolLooksKey];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 900) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    Probe *view = [[Probe alloc] initWithFrame:NSMakeRect(0, split ? 450 : 0, 600, split ? 450 : 900)];
    Probe *second = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 600, 450)];
    Owner *owner = [Owner new];
    NSUndoManager *undo = owner.undo = [NSUndoManager new];
    owner.removed = [NSMutableArray array];
    owner.myPDFKitView = view;
    owner.myPDFKitView2 = split ? second : nil;
    view.myDocument = owner; second.myDocument = owner;
    Probe *other = split ? second : view;
    view->_editMode = YES; second->_editMode = YES;
    [window.contentView addSubview:view];
    if (split) [window.contentView addSubview:second];
    __block PDFDocument *document = nil; __block PDFPage *one = nil, *two = nil; __block PDFAnnotation *X = nil, *Y = nil;
    PDFAnnotation *(^Make)(PDFAnnotationSubtype, CGFloat) = ^PDFAnnotation *(PDFAnnotationSubtype type, CGFloat y) {
        PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, y, 80, 20) forType:type withProperties:nil];
        a.contents = @"before"; a.color = NSColor.yellowColor;
        return a;
    };
    // A saved PDF with X on the first page and Y on the second.
    void (^Fresh)(void) = ^{
        [view deSelectAll]; [second deSelectAll];
        [undo removeAllActions];
        document = [PDFDocument new];
        [document insertPage:[PDFPage new] atIndex:0]; [document insertPage:[PDFPage new] atIndex:1];
        one = [document pageAtIndex:0]; two = [document pageAtIndex:1];
        X = Make(PDFAnnotationSubtypeFreeText, 700); Y = Make(PDFAnnotationSubtypeFreeText, 700);
        [one addAnnotation:X]; [two addAnnotation:Y];
        view.document = document;
        if (split) second.document = document;
        [view layoutDocumentView]; [second layoutDocumentView];
    };
    PDFAnnotation *(^Add)(Probe *, PDFPage *, PDFAnnotationSubtype, CGFloat) = ^PDFAnnotation *(Probe *part, PDFPage *page, PDFAnnotationSubtype type, CGFloat y) {
        PDFAnnotation *a = Make(type, y);
        Act(undo, ^{ [part deSelectAll]; [part putNewAnnotation:a onPage:page withoutPopup:YES]; });
        return a;
    };
    void (^Delete)(Probe *, PDFAnnotation *) = ^(Probe *part, PDFAnnotation *a) { Act(undo, ^{ [part selectAnnotation:a]; [part delete:nil]; }); };
    ColorSource *panel = [ColorSource new];
    void (^Color)(Probe *, PDFAnnotation *, NSColor *) = ^(Probe *part, PDFAnnotation *a, NSColor *color) {
        Act(undo, ^{ [part selectAnnotation:a]; panel.color = color; [part changeColor:(id)panel]; });
    };
    void (^Undo)(void) = ^{ [view undo:nil]; EndEvent(undo); };
    void (^Redo)(void) = ^{ [other redo:nil]; EndEvent(undo); };
    void (^Save)(void) = ^{ TSAnnotationNoteFullSave(document, TSAnnotationEditGeneration(document)); };
#define DIRTY(want, ...) C(TSAnnotationIsDirty(document) == (want) && TSAnnotationMayDiscard(document, TSAnnotationTokenClose) == !(want), __VA_ARGS__)

    Fresh();
    PDFAnnotation *A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
    DIRTY(YES, @"an annotation added");
    Color(other, A, NSColor.redColor);
    Act(undo, ^{ [view selectAnnotation:A]; });
    Drag(view, one, NSMakePoint(NSMidX(A.bounds), NSMidY(A.bounds)), 30, 20);
    DIRTY(YES, @"and changed");
    Delete(view, A);
    DIRTY(NO, @"added, colored, moved and deleted: nothing to save (%@)", Names(one));
    Undo();
    DIRTY(YES, @"the deletion undone: to save");
    Redo();
    DIRTY(NO, @"and redone: nothing to save");
    Undo(); Undo(); Undo(); Undo();
    C([one.annotations isEqual:@[X]], @"all undone (%@)", Names(one));
    DIRTY(NO, @"all undone: nothing to save");

    // Its text, written in the window.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeFreeText, 300);
    TSAnnotationTextPopover *pop = [TSAnnotationTextPopover new];
    [pop showForAnnotation:A inView:view relativeToView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)]];
    pop.textView.string = @"other"; Act(undo, ^{ [pop finishWithReason:TSAnnotationTextFinishCommit]; });
    Delete(view, A);
    DIRTY(NO, @"added, written and deleted: nothing to save");

    // Several, on both pages, deleted in another order.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
    PDFAnnotation *B = Add(other, two, PDFAnnotationSubtypeCircle, 300), *D = Add(view, one, PDFAnnotationSubtypeText, 200);
    Color(view, B, NSColor.redColor);
    Delete(view, A); DIRTY(YES, @"two of three left"); Delete(view, D); DIRTY(YES, @"one of three left");
    Delete(other, B); DIRTY(NO, @"three added and deleted: nothing to save (%@, %@)", Names(one), Names(two));

    // Another annotation changed or deleted meanwhile is not forgotten, before or after, on any page.
    for (int order = 0; order < 2; order++) for (int erase = 0; erase < 2; erase++) for (int page = 0; page < 2; page++) {
        Fresh();
        PDFAnnotation *old = page ? Y : X;
        if (order == 0) A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
        if (erase) Delete(other, old); else Color(other, old, NSColor.redColor);
        if (order == 1) A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
        Delete(view, A);
        DIRTY(YES, @"one that was there was %@ %@ (page %d): to save", erase ? @"deleted" : @"changed", order ? @"before" : @"meanwhile", page + 1);
        // All taken back, one after the other.
        Undo(); Undo(); Undo();
        DIRTY(NO, @"and all undone: nothing to save");
    }
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
    Color(view, X, NSColor.redColor); Undo(); Delete(view, A);
    DIRTY(NO, @"the change of the other undone first: nothing to save");
    Color(view, X, NSColor.redColor); Color(view, X, NSColor.yellowColor);
    DIRTY(YES, @"a color put back by hand has another date: to save");

    // Saved in between.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300); Save(); DIRTY(NO, @"saved");
    Delete(view, A); DIRTY(YES, @"saved with it, then deleted: to save");
    Undo(); DIRTY(NO, @"and put back: nothing to save"); Redo(); DIRTY(YES, @"and deleted again: to save");
    Undo();
    B = Add(view, one, PDFAnnotationSubtypeCircle, 200); Color(view, B, NSColor.redColor); Delete(view, B);
    DIRTY(NO, @"another added to the saved PDF and deleted: nothing to save");
    B = Add(view, one, PDFAnnotationSubtypeCircle, 200); Delete(view, A); Delete(view, B);
    DIRTY(YES, @"the saved one deleted as well: to save");
    // A save begun with A on the page ends after A was deleted.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
    NSUInteger generation = TSAnnotationEditGeneration(document);
    Delete(view, A); TSAnnotationNoteFullSave(document, generation);
    DIRTY(YES, @"the file has the one deleted meanwhile: to save");

    // One that was there deleted and put back meanwhile.
    for (int twice = 0; twice < 2; twice++) {
        Fresh();
        A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
        Delete(other, X); Undo();
        if (twice) { Redo(); DIRTY(YES, @"it is deleted again"); Undo(); }
        Delete(view, A);
        DIRTY(NO, @"the other one deleted and put back: nothing to save (%@)", Names(one));
    }
    // With the history of the annotations what was added is forgotten, as when image streams are removed.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300); NSUInteger with = TSAnnotationContent(document);
    TSAnnotationNoteEdit(document); TSAnnotationHistoryForget(undo, document); TSAnnotationRestoreContent(document, with);
    Delete(view, A); DIRTY(YES, @"the history forgotten: to save");

    // Saved by itself once the mouse is up, but before the drag ends: the place and the date together.
    Fresh();
    X.modificationDate = nil;
    NSURL *place = [NSURL fileURLWithPath:[@(getenv("TMPDIR")) stringByAppendingPathComponent:@"drag.pdf"]];
    C(TSAnnotationWriteAllPages(document, place, nil), @"the first save");
    TSAnnotationAutosaver *saver = [[TSAnnotationAutosaver alloc] initWithModel:document url:place delay:0.05];
    saver.isEditing = ^BOOL { return [view annotationDragUnderway] || (split && [second annotationDragUnderway]); };
    NSPoint inside = NSMakePoint(NSMidX(X.bounds), NSMidY(X.bounds)), beside = NSMakePoint(inside.x + 25, inside.y);
    Act(undo, ^{ [other annotationMouseDown:Mouse(other, NSEventTypeLeftMouseDown, inside, one)]; });
    Act(undo, ^{ [other annotationMouseDragged:Mouse(other, NSEventTypeLeftMouseDragged, beside, one)]; });
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    DIRTY(YES, @"during the drag the save waits");
    Act(undo, ^{ [other annotationMouseUp:Mouse(other, NSEventTypeLeftMouseUp, beside, one)]; });
    for (NSDate *end = [NSDate dateWithTimeIntervalSinceNow:3]; TSAnnotationIsDirty(document) && end.timeIntervalSinceNow > 0;)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    PDFAnnotation *written = [[[PDFDocument alloc] initWithURL:place] pageAtIndex:0].annotations.firstObject;
    C(!TSAnnotationIsDirty(document) && written.modificationDate != nil && fabs(written.bounds.origin.x - X.bounds.origin.x) < 0.01 && X.modificationDate != nil
      && fabs([written.modificationDate timeIntervalSinceDate:X.modificationDate]) < 1.5, @"then the place and the date are saved (%@, %@)", NSStringFromRect(written.bounds), written.modificationDate);
    // The Preview goes to another window during a drag, and the mouse goes up elsewhere.
    X.modificationDate = nil;
    inside = NSMakePoint(NSMidX(X.bounds), NSMidY(X.bounds));
    Act(undo, ^{ [other annotationMouseDown:Mouse(other, NSEventTypeLeftMouseDown, inside, one)]; });
    Act(undo, ^{ [other annotationMouseDragged:Mouse(other, NSEventTypeLeftMouseDragged, NSMakePoint(inside.x + 25, inside.y), one)]; });
    DIRTY(YES, @"dragged once more");
    Act(undo, ^{ [other viewWillMoveToWindow:other.window]; });
    C([other annotationDragUnderway], @"the same window does not end the drag");
    Act(undo, ^{ [other viewWillMoveToWindow:nil]; });
    C(!other->_dragging, @"another window: what is changed next is drawn in both parts again");
    for (NSDate *end = [NSDate dateWithTimeIntervalSinceNow:3]; TSAnnotationIsDirty(document) && end.timeIntervalSinceNow > 0;)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    written = [[[PDFDocument alloc] initWithURL:place] pageAtIndex:0].annotations.firstObject;
    C(!TSAnnotationIsDirty(document) && written.modificationDate != nil && fabs(written.bounds.origin.x - X.bounds.origin.x) < 0.01,
      @"another window ends the drag, and it is saved (%@, %@)", NSStringFromRect(written.bounds), written.modificationDate);
    [saver stop];

    // Something lost for good, or the file gone.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300); TSAnnotationNoteLoss(document); Color(view, A, NSColor.redColor); Delete(view, A);
    DIRTY(YES, @"after a loss: to save"); Save(); DIRTY(NO, @"and saved");
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
    TSAnnotationNoteLoss(document); Color(view, A, NSColor.redColor); NSUInteger lossy = TSAnnotationContent(document); Delete(view, A);
    C(TSAnnotationContent(document) > lossy, @"after a loss no earlier content comes back");
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300); Save(); TSAnnotationForgetSave(document); Delete(view, A);
    DIRTY(YES, @"without the file it was saved to: to save");
    // "Don't Save" given with the annotation does not hold once it is back.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300); TSAnnotationApproveDiscard(document, TSAnnotationTokenClose);
    Delete(view, A); Undo();
    DIRTY(YES, @"Don't Save no longer holds");

    // Told of what does not fit the page: as any other edit.
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300); B = Add(view, two, PDFAnnotationSubtypeSquare, 300);
    [one removeAnnotation:X];
    Delete(view, A); Delete(view, B);
    DIRTY(YES, @"one that went unnoticed from another page: to save");
    Fresh();
    A = Make(PDFAnnotationSubtypeSquare, 300); [one addAnnotation:A];
    TSAnnotationNoteAddition(document, A, one, @[]);
    Delete(view, A);
    DIRTY(YES, @"added to a page that was not as told: to save");
    Fresh();
    A = Add(view, one, PDFAnnotationSubtypeSquare, 300);
    NSArray *all = one.annotations; [one removeAnnotation:X]; [one removeAnnotation:A];
    TSAnnotationNoteRemoval(document, A, one, all);
    DIRTY(YES, @"one that was there went along: to save");

    // A mark of three lines, each of its own length, is moved as it is.
    NSArray<NSValue *> *(^Corners)(void) = ^{
        CGFloat v[][2] = {{0, 50.4}, {120.1, 50.4}, {0, 37}, {120.1, 37}, {20.15, 32}, {120.1, 32}, {20.15, 19}, {120.1, 19}, {0, 13}, {60.37, 13}, {0, 0}, {60.37, 0}};
        NSMutableArray *list = [NSMutableArray array];
        for (int i = 0; i < 12; i++) [list addObject:[NSValue valueWithPoint:NSMakePoint(v[i][0], v[i][1])]];
        return (NSArray<NSValue *> *)list;
    };
    BOOL (^Like)(PDFAnnotation *, NSArray<NSValue *> *) = ^BOOL(PDFAnnotation *a, NSArray<NSValue *> *want) {
        NSArray<NSValue *> *have = a.quadrilateralPoints;
        if (have.count != want.count) return NO;
        for (NSUInteger i = 0; i < want.count; i++)
            if (hypot(have[i].pointValue.x - want[i].pointValue.x, have[i].pointValue.y - want[i].pointValue.y) > 0.01) return NO;
        return YES;
    };
    for (PDFAnnotationSubtype type in @[PDFAnnotationSubtypeHighlight, PDFAnnotationSubtypeUnderline, PDFAnnotationSubtypeStrikeOut]) for (int turn = 0; turn < 360; turn += 90) {
        Fresh();
        one.rotation = turn; [view layoutDocumentView];
        PDFAnnotation *mark = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200.3, 400.7, 120.1, 50.4) forType:type withProperties:nil];
        mark.quadrilateralPoints = Corners(); mark.modificationDate = nil;
        [one addAnnotation:mark];
        NSRect was = mark.bounds;
        Drag(view, one, NSMakePoint(NSMidX(was), NSMidY(was)), 0, 30);
        C(Like(mark, Corners()) && NSEqualRects(mark.bounds, was) && mark.modificationDate == nil, @"%@, turned %d: dragged up it stays (%@)", type, turn, NSStringFromRect(mark.bounds));
        DIRTY(NO, @"%@, turned %d: dragged up, nothing to save", type, turn);
        Drag(view, one, NSMakePoint(NSMidX(was), NSMidY(was)), 24, 10);
        C(Like(mark, Corners()) && fabs(mark.bounds.origin.x - 224) < 1 && mark.bounds.origin.y == was.origin.y && NSEqualSizes(mark.bounds.size, was.size),
          @"%@, turned %d: moved with its lines (%@, %lu corners)", type, turn, NSStringFromRect(mark.bounds), (unsigned long)mark.quadrilateralPoints.count);
        C([Title(view, NO) isEqual:@"Undo Move Annotation"], @"Edit says '%@'", Title(view, NO));
        DIRTY(YES, @"%@, turned %d: moved, to save", type, turn);
        Undo();
        C(Like(mark, Corners()) && NSEqualRects(mark.bounds, was) && mark.modificationDate == nil, @"%@, turned %d: put back (%@)", type, turn, NSStringFromRect(mark.bounds));
        DIRTY(NO, @"%@, turned %d: put back, nothing to save", type, turn);
        Redo();
        C(Like(mark, Corners()) && fabs(mark.bounds.origin.x - 224) < 1, @"%@, turned %d: moved again", type, turn);
        PDFAnnotation *read = nil;
        for (PDFAnnotation *each in [[[PDFDocument alloc] initWithData:document.dataRepresentation] pageAtIndex:0].annotations) if ([each.type isEqual:mark.type]) read = each;
        C(Like(read, Corners()) && fabs(read.bounds.origin.x - mark.bounds.origin.x) < 0.01, @"%@, turned %d: so it is in the file (%@)", type, turn, NSStringFromRect(read.bounds));
        // Where others have the box that resizes them, it is moved as well.
        [view deSelectAll];
        NSRect box = [view resizeThumbForRect:mark.bounds rotation:turn], before = mark.bounds;
        Drag(view, one, NSMakePoint(NSMidX(box), NSMidY(box)), -20, 0);
        C(Like(mark, Corners()) && NSEqualSizes(mark.bounds.size, before.size), @"%@, turned %d: not resized (%@)", type, turn, NSStringFromRect(mark.bounds));
    }
    // One line is resized as before; taken back to its size, it has its corners again.
    Fresh();
    PDFAnnotation *line = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200, 400, 100, 20) forType:PDFAnnotationSubtypeHighlight withProperties:nil];
    NSArray<NSValue *> *slanted = @[[NSValue valueWithPoint:NSMakePoint(0, 16)], [NSValue valueWithPoint:NSMakePoint(100, 20)], [NSValue valueWithPoint:NSMakePoint(0, 0)], [NSValue valueWithPoint:NSMakePoint(100, 4)]];
    line.quadrilateralPoints = slanted; [one addAnnotation:line];
    NSRect box = [view resizeThumbForRect:line.bounds rotation:0];
    NSPoint grip = NSMakePoint(NSMidX(box), NSMidY(box));
    Act(undo, ^{ [view annotationMouseDown:Mouse(view, NSEventTypeLeftMouseDown, grip, one)]; });
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(grip.x + 40, grip.y), one)]; });
    C(fabs(NSWidth(line.bounds) - 140) < 1.5 && fabs(line.quadrilateralPoints[1].pointValue.x - NSWidth(line.bounds)) < 0.01, @"one line is made longer (%@, %@)", NSStringFromRect(line.bounds), line.quadrilateralPoints);
    Act(undo, ^{ [view annotationMouseDragged:Mouse(view, NSEventTypeLeftMouseDragged, grip, one)]; });
    Act(undo, ^{ [view annotationMouseUp:Mouse(view, NSEventTypeLeftMouseUp, grip, one)]; });
    C(Like(line, slanted), @"back at its size it is as it was (%@, %@)", NSStringFromRect(line.bounds), line.quadrilateralPoints);
    DIRTY(NO, @"and there is nothing to save");

    // A text without a background gets none again; another color is an edit.
    Fresh();
    X.color = NSColor.clearColor;
    C(X.color == nil, @"no background");
    Color(view, X, NSColor.clearColor);
    DIRTY(NO, @"no background again: nothing to save");
    Color(view, X, NSColor.redColor); DIRTY(YES, @"a background: to save");
    Color(view, X, NSColor.clearColor); C(X.color == nil, @"and taken off"); DIRTY(YES, @"and taken off: to save");
    [window close];
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    RunCase(@"not split", NO, NO, NO);
    RunCase(@"split, top part", YES, NO, NO);
    RunCase(@"split, bottom part", YES, YES, NO);
    RunCase(@"split, top part, undone in the bottom one", YES, NO, YES);
    RunCase(@"split, bottom part, undone in the top one", YES, YES, YES);
    RunAdditions(@"added and deleted", NO);
    RunAdditions(@"added and deleted, split", YES);
    if (failures) { printf("%d failures\n", failures); return 1; }
    puts("PASS: annotations added, deleted, moved, resized, retyped, recolored and given another font are undone and redone, not split and in both parts of a split Preview; a note deleted with its open popup is saved without either, and no part keeps the popup selected");
} return 0; }
'''

def note_pdf():
    """A page with a note and its open popup, linked both ways, as other apps write them."""
    stream = 'q 1 1 1 rg 0 0 600 800 re f Q\n'
    objs = ['<< /Type /Catalog /Pages 2 0 R >>', '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
            '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << >> /Contents 4 0 R /Annots [5 0 R 6 0 R] >>',
            f'<< /Length {len(stream)} >>\nstream\n{stream}endstream',
            '<< /Type /Annot /Subtype /Text /Rect [300 540 324 564] /Contents (MEMO) /Name /Note /C [1 1 0] /Popup 6 0 R /F 4 >>',
            '<< /Type /Annot /Subtype /Popup /Rect [330 420 510 540] /Parent 5 0 R /Open true /F 4 >>']
    data = b'%PDF-1.7\n'
    offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(data))
        data += f'{i} 0 obj\n{o}\nendobj\n'.encode()
    xref = len(data)
    data += f'xref\n0 {len(objs) + 1}\n0000000000 65535 f \n'.encode()
    for offset in offsets:
        data += f'{offset:010d} 00000 n \n'.encode()
    data += f'trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode()
    return data

with tempfile.TemporaryDirectory(prefix='texshop-annotation-undo-') as tmp:
    p = Path(tmp)
    (p / 'note-open-popup.pdf').write_bytes(note_pdf())
    (p / 'main.m').write_text(source, encoding='utf-8')
    for n, text in files.items():
        (p / n).write_text(text, encoding='utf-8')
    preview = source_file(root, 'TSAnnotationHistory.m').parent
    build = subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-I', str(preview), '-fobjc-arc', '-w', '-mmacosx-version-min=14.0',
                            '-framework', 'Cocoa', '-framework', 'Quartz', str(p / 'main.m')] + [str(p / n) for n in files] + ['-o', str(p / 'probe')],
                           capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-3000:])
    result = subprocess.run([str(p / 'probe')], timeout=120, capture_output=True, text=True,
                            env={'TMPDIR': tmp + '/', 'HOME': tmp, 'CFFIXED_USER_HOME': tmp, 'PATH': '/usr/bin:/bin'})
    print(result.stdout, end='')
    print(result.stderr[-2000:], end='', file=sys.stderr)
    if mutation:
        if not require_failed_check(mutation, result):
            sys.exit(f'FAIL: mutation {mutation} was not detected')
        sys.exit(1)
    if result.returncode or strings_failures:
        sys.exit(1)
