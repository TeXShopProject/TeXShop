#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""A click on a note of a PDF opens it in TeXShop's own popover, to read or, with Option in edit mode, to write (#123).

So does a click on the icon PDFKit puts beside a commented highlight, underline or strikethrough.
Compiles the production -noteAtPoint:, -commentOfIcon:, -hitTest:, -noteMouseDown:, -noteMouseUp: and TSAnnotationTextPopover. No window is shown.
--mutation NAME breaks the production code in one place: the test must then fail."""
import argparse, pathlib, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
KIT, POPOVER, HISTORY = 'kit', 'popover', 'history'
MUTATIONS = {
    'textkit2': (POPOVER, '[NSTextView textViewUsingTextLayoutManager:NO]', '[NSTextView textViewUsingTextLayoutManager:YES]'),
    'command-opens': (KIT, '(NSEventModifierFlagCommand | NSEventModifierFlagControl)', '(NSEventModifierFlagControl)'),
    'control-opens': (KIT, '(NSEventModifierFlagCommand | NSEventModifierFlagControl)', '(NSEventModifierFlagCommand)'),
    'edit-click-opens': (KIT, '    if (_editMode && icon == nil && ! ([theEvent modifierFlags] & NSEventModifierFlagOption))\n        return NO;\n', ''),
    'edit-icon-does-nothing': (KIT, 'if (_editMode && icon == nil && ', 'if (_editMode && '),
    'icon-is-pdfkits': (KIT, '        return self;\n    return [super hitTest: point];\n', '        return [super hitTest: point];\n    return [super hitTest: point];\n'),
    'by-place-only': (KIT, 'if ([icons count] == [comments count])', 'if (NO)'),
    'order-against-place': (KIT, 'if (annotation != inOrder && distanceOf(annotation) <= 0.5)', 'if (NO)'),
    'moved-is-unsure': (KIT, 'if (annotation != inOrder && distanceOf(annotation) <= 0.5)', 'if (annotation != inOrder)'),
    'first-text-keeps-icons': (POPOVER, '            if (!hadText && [TSAnnotationTextPopover isComment:annotation])\n                TSAnnotationPutOnPageAgain(annotation);\n', ''),
    'undone-text-keeps-icons': (HISTORY, '    if (TSIsMarkup(record.annotation) && hadText != (record.annotation.contents != nil))\n        TSAnnotationPutOnPageAgain(record.annotation);\n', ''),
    'first-text-of-a-note-moves-icons': (POPOVER, 'if (!hadText && [TSAnnotationTextPopover isComment:annotation])', 'if (!hadText)'),
    'popup-left-on-page': (HISTORY, '    if (popup != nil && [order indexOfObjectIdenticalTo:popup] != NSNotFound)\n        [page removeAnnotation:popup];\n    [page', '    [page'),
    'icon-made-again-is-another': (KIT, '_pressedOnIcon ? icon != nil && [self commentOfIcon: icon] == note', '_pressedOnIcon ? icon != nil && icon == pressedIcon',
                                  '- (BOOL)noteMouseDown: (NSEvent *)theEvent\n{', 'static __weak NSImageView *pressedIcon;\n- (BOOL)noteMouseDown: (NSEvent *)theEvent\n{',
                                  '    _pressedOnIcon = icon != nil;', '    pressedIcon = icon; _pressedOnIcon = icon != nil;'),
    'popup-icon-not-counted': (POPOVER, 'if (popup != nil && ', 'if (NO && '),
    'popup-taken-for-the-next': (POPOVER, '            [comments addObject:comment];', '            [comments insertObject:comment atIndex:[comments containsObject:comment] ? [comments indexOfObject:comment] : comments.count];'),
    'text-of-a-popup-alone': (POPOVER, 'comment == nil && annotation.contents != nil && ', 'comment == nil && '),
    'icon-at-the-rectangle': (POPOVER, 'if (corners.count >= 4) {', 'if (NO) {'),
    'by-order-always': (KIT, 'if ([icons count] == [comments count])', 'if (YES)'),
    'another-icon-at-its-place': (KIT, ' > 0.01)\n            return nil;', ' > 0.01)\n            continue;'),
    'page-of-the-icon-itself': (KIT, 'NSMidX([sheet bounds]), NSMidY([sheet bounds])) fromView: sheet]', 'NSMidX([icon bounds]), NSMidY([icon bounds])) fromView: icon]'),
    'any-of-several': (KIT, '        if (found != nil && found != annotation)\n            return nil;\n', ''),
    'any-image-taken': (KIT, ' && [NSBundle bundleForClass: [view class]] == [NSBundle bundleForClass: [PDFView class]]', ''),
    'hidden-comment-written': (KIT, '    if (_editMode && ! [self annotationCanBeSelected: note])\n        return NO;\n', ''),
    'released-on-another-icon': (KIT, 'icon != nil && [self commentOfIcon: icon] == note : ', 'YES : '),
    'empty-comment': (POPOVER, 'type.length == 0 || (annotation.contents == nil && annotation.popup == nil)', 'type.length == 0'),
    'emptied-is-pdfkits': (POPOVER, 'comment == nil && annotation.contents != nil && ', 'comment == nil && annotation.contents.length > 0 && '),
    'square-comment': (POPOVER, '@"Underline", @"StrikeOut"]', '@"Underline", @"StrikeOut", @"Square"]'),
    'comment-not-edited': (POPOVER, ' || [self isComment:annotation];', ';'),
    'comment-aligned': (POPOVER, ' || [TSAnnotationTextPopover isComment:annotation];', ';'),
    'comment-not-read': (POPOVER, '!([TSAnnotationTextPopover isNote:note] || [TSAnnotationTextPopover isComment:note])', '![TSAnnotationTextPopover isNote:note]'),
    'comment-at-its-middle': (POPOVER, '    if ([self isNote:annotation])\n        return bounds;\n', '    return bounds;\n'),
    'comment-styled-text-stays': (HISTORY, ', @"Highlight", @"Underline", @"StrikeOut"]', ']'),
    'bottom-first': (KIT, '[[page annotations] reverseObjectEnumerator]', '[page annotations]'),
    'released-elsewhere': (KIT, '_pressedNoteWasOpen || ! releasedOnIt', '_pressedNoteWasOpen'),
    'second-click-reopens': (KIT, '_pressedNoteWasOpen || ', ''),
    'any-annotation': (KIT, 'if ([TSAnnotationTextPopover isNote: annotation])', 'if (YES)'),
    'covered-opens': (KIT, '        if (TSAnnotationCovers(annotation))\n            return nil;\n', ''),
    'double-click-closes': (KIT, '[theEvent clickCount] > 1 || ', ''),
    'double-click-is-outside': (POPOVER, ' && event.clickCount < 2', ''),
    'stays-while-scrolling': (POPOVER, '    if (readOnly)\n        [self followPlaceInView:view];\n', ''),
    'closes-when-settling': (POPOVER, 'fabs(NSMinX(now) - NSMinX(_notePlace)) < 1', 'NO'),
    'reads-without-window': (POPOVER, 'view.window == nil || ', ''),
    'styled-text-of-the-first': (HISTORY, 'TSStringInDictionary(at(i), "RC")', 'TSStringInDictionary(at(0), "RC")'),
    'only-notes': (HISTORY, '@[@"Text", @"FreeText", ', '@[@"Text", '),
    'always-by-number': (HISTORY, '        if (inOrder) {\n', '        if (i < indexes.count) {\n'),
    'styled-text-of-another': (HISTORY, 'found == 1 && others == 0', 'found > 0'),
    'loss-counts-as-saved': (HISTORY, '        TSAnnotationNoteLoss(annotation.page.document);\n', '        ;\n'),
    'styled-text-not-undone': (HISTORY, '    self.styledText = styled.text;\n', ''),
    'reading-writes': (POPOVER, '    if (_readOnly)\n        return NO;\n', ''),
    'reading-editable': (POPOVER, '    _textView.editable = !readOnly;', '    _textView.editable = YES;'),
    'styled-text-stays': (HISTORY, '    TSSetStyledText(annotation, nil);\n', ''),
    'note-size-compared': (HISTORY, '    if ([annotation.type isEqualToString:@"Text"])\n        return YES;\n', ''),
    'note-alignment': (POPOVER, '        if (!_note)\n            annotation.alignment', '        annotation.alignment'),
    'system-style': (POPOVER, 'style.font ?: ', ''),
    'style-not-live': (POPOVER, '    if (self.shown && _note)\n        [self updateStyle];\n', ''),
}
PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TestAppKitIsolation.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationHistory.h"
#import "TSAnnotationList.h"
#import "TSAnnotationTextPopover.h"
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
@interface TSAnnotationTextPopover (Test)
- (BOOL)isOutsideClick:(NSEvent *)event;
@end
@interface Owner : NSObject
@property (strong) PDFAnnotation *open;
@property (strong) NSMutableArray<PDFAnnotation *> *read;
@property NSInteger edits;
@end
@implementation Owner
- (BOOL)annotationNoteIsOpen:(PDFAnnotation *)note { return note == self.open; }
- (void)showAnnotationNote:(PDFAnnotation *)note inView:(PDFView *)view { [self.read addObject:note]; }
- (void)editAnnotationText:(id)sender { self.edits++; }
@end
@interface Probe : PDFView <TSAnnotationSelecting> {
@public
    PDFAnnotation *_pressedNote, *_activeAnnotation;
    BOOL _pressedOnIcon;
    BOOL _pressedNoteWasOpen, _editMode, _mouseDownInAnnotation;
    TSAnnotationNoteStyle *style;
    NSUndoManager *undo;
}
@property (strong) Owner *myDocument;
@end
@interface LockedDocument : PDFDocument
@property BOOL pretendsLocked;
@end
@implementation LockedDocument
- (BOOL)isLocked { return self.pretendsLocked || [super isLocked]; }
@end
@@COVERS@@
@implementation Probe
- (NSUndoManager *)annotationUndoManager { return undo; }
- (void)annotationHistoryWillRemove:(PDFAnnotation *)a {}
- (void)annotationHistoryShow:(PDFAnnotation *)a {}
- (void)annotationTextChanged:(PDFAnnotation *)a from:(TSAnnotationLook *)before content:(NSUInteger)content { TSAnnotationHistoryRecordChange((id)self, a, before, TSAnnotationChangeText, content); }
- (PDFAnnotation *)selectedAnnotationForEditing { return _activeAnnotation; }
@@SELECTABLE@@
- (void)endAnnotationDrag {}
- (void)selectAnnotation:(PDFAnnotation *)a { _activeAnnotation = a; }
- (TSAnnotationNoteStyle *)annotationNoteStyle { return style; }
@@METHODS@@
@end
static PDFAnnotation *Make(PDFPage *page, NSString *type, NSRect bounds, NSString *text) {
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:bounds forType:(PDFAnnotationSubtype)type withProperties:nil];
    a.contents = text;
    [page addAnnotation:a];
    return a;
}
static NSInteger clicks = 1;
static BOOL Click(Probe *view, PDFPage *page, NSPoint down, NSPoint up, NSEventModifierFlags flags) {
    NSPoint d = [view convertPoint:[view convertPoint:down fromPage:page] toView:nil], u = [view convertPoint:[view convertPoint:up fromPage:page] toView:nil];
    NSInteger number = view.window.windowNumber;
    BOOL taken = [view noteMouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:d modifierFlags:flags timestamp:0 windowNumber:number context:nil eventNumber:1 clickCount:clicks pressure:1]];
    BOOL tookUp = [view noteMouseUp:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:u modifierFlags:flags timestamp:0 windowNumber:number context:nil eventNumber:1 clickCount:1 pressure:0]];
    Check(taken == tookUp, @"what takes the press takes the release");
    return taken;
}
int main(int argc, const char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    LockedDocument *pdf = [LockedDocument new];
    [pdf insertPage:[PDFPage new] atIndex:0];
    PDFPage *page = [pdf pageAtIndex:0];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 900) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    Probe *view = [[Probe alloc] initWithFrame:NSMakeRect(0, 0, 700, 900)];
    view.document = pdf; view.autoScales = NO; view.scaleFactor = 1; view.myDocument = [Owner new]; view.myDocument.read = [NSMutableArray array];
    [window.contentView addSubview:view];
    [view layoutDocumentView];
    PDFAnnotation *below = Make(page, PDFAnnotationSubtypeText, NSMakeRect(100, 500, 24, 24), @"below");
    PDFAnnotation *above = Make(page, PDFAnnotationSubtypeText, NSMakeRect(110, 500, 24, 24), @"above");
    Make(page, PDFAnnotationSubtypeSquare, NSMakeRect(300, 500, 40, 40), @"square");
    NSPoint both = NSMakePoint(117, 512), one = NSMakePoint(104, 512), nothing = NSMakePoint(200, 300);
    Owner *owner = view.myDocument;

    // Reading.
    Check(Click(view, page, one, one, 0) && owner.read.lastObject == below, @"a click opens the note");
    Check(Click(view, page, both, both, 0) && owner.read.lastObject == above, @"where two overlap, the one drawn last");
    NSUInteger count = owner.read.count;
    Check(!Click(view, page, nothing, nothing, 0), @"a click beside the notes is the PDF's");
    Check(!Click(view, page, NSMakePoint(320, 520), NSMakePoint(320, 520), 0), @"a click on another annotation is the PDF's");
    Check(!Click(view, page, one, one, NSEventModifierFlagCommand), @"a Command-click syncs with the source");
    Check(!Click(view, page, one, one, NSEventModifierFlagControl), @"a Control-click opens the contextual menu");
    Check(Click(view, page, one, nothing, 0) && owner.read.count == count, @"released beside the note, it stays closed");
    owner.open = below;
    Check(Click(view, page, one, one, 0) && owner.read.count == count, @"a click on the open note only closes it");
    clicks = 2;
    Check(Click(view, page, one, one, 0) && owner.read.count == count, @"the second click of a double click leaves the note open");
    owner.open = nil;
    Check(Click(view, page, one, one, 0) && owner.read.count == count, @"and one it closed closed");
    clicks = 1;
    // Under what takes the click itself.
    PDFAnnotation *cover = Make(page, PDFAnnotationSubtypeFreeText, NSMakeRect(90, 490, 60, 60), @"cover");
    cover.color = NSColor.whiteColor;
    Check(!Click(view, page, one, one, 0) && owner.read.count == count, @"a note under a text with a background is not reached");
    cover.color = NSColor.clearColor;
    Check(Click(view, page, one, one, 0) && owner.read.count == ++count, @"a note under a text without one is");
    [page removeAnnotation:cover];
    PDFAnnotation *link = Make(page, PDFAnnotationSubtypeLink, NSMakeRect(90, 490, 60, 60), nil);
    Check(!Click(view, page, one, one, 0) && owner.read.count == count, @"a link over a note keeps its click");
    [page removeAnnotation:link];
    [below setValue:@2 forAnnotationKey:PDFAnnotationKeyFlags];
    Check(!Click(view, page, one, one, 0) && owner.read.count == count, @"a hidden note is not opened");
    [below setValue:@4 forAnnotationKey:PDFAnnotationKeyFlags];
    pdf.pretendsLocked = YES;
    Check(!Click(view, page, one, one, 0), @"a locked PDF opens no note");
    pdf.pretendsLocked = NO;

    // Edit mode.
    view->_editMode = YES;
    Check(!Click(view, page, one, one, 0), @"in edit mode a click selects and moves");
    Check(Click(view, page, one, one, NSEventModifierFlagOption) && owner.edits == 1 && view->_activeAnnotation == below && owner.read.count == count, @"an Option-click writes the note");

    // The popover, in the font of Settings and the colors of the theme.
    view->style = [[TSAnnotationNoteStyle alloc] initWithFont:[NSFont fontWithName:@"Helvetica" size:19] textColor:NSColor.yellowColor backgroundColor:NSColor.blackColor];
    TSAnnotationTextPopover *popover = [TSAnnotationTextPopover new];
    [popover showNoteForReading:below inView:view];
    Check(popover.shown && popover.readOnly && !popover.textView.editable && popover.textView.selectable && [popover.textView.string isEqualToString:@"below"], @"a note is read, not written");
    Check(!popover.textView.textLayoutManager, @"a note uses TextKit 1");
    Check(popover.okButton.hidden && popover.alignmentControl.hidden, @"reading shows the text alone");
    Check([popover.textView.font.fontName isEqualToString:@"Helvetica"] && popover.textView.font.pointSize == 19, @"the font of Settings");
    Check([popover.textView.textColor isEqual:NSColor.yellowColor] && [popover.textView.backgroundColor isEqual:NSColor.blackColor], @"the colors of the theme");
    view->style = [[TSAnnotationNoteStyle alloc] initWithFont:[NSFont fontWithName:@"Courier" size:12] textColor:NSColor.redColor backgroundColor:NSColor.whiteColor];
    [popover updateNoteStyle];
    Check([popover.textView.font.fontName isEqualToString:@"Courier"] && [popover.textView.textColor isEqual:NSColor.redColor], @"an open note follows the settings");
    popover.textView.string = @"changed";
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    Check([below.contents isEqualToString:@"below"] && !popover.shown, @"reading writes nothing");
    // A press outside closes it, but not the second one of the double click that opened it.
    [popover showNoteForReading:below inView:view];
    for (NSInteger each = 1; each < 3; each++) {
        NSEvent *press = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(10, 10) modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:each pressure:1];
        Check([popover isOutsideClick:press] == (each == 1), @"only the first press of a double click is outside");
    }
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    // The page moves under it: it closes, while a note being written, which hangs from the toolbar, stays.
    [popover showNoteForReading:below inView:view];
    view.scaleFactor = 1.5;
    Check(!popover.shown, @"a note being read closes when the page is zoomed");
    view.scaleFactor = 1;
    // PDFKit settling the pages by less than a point is no move; a scroll is one.
    NSClipView *clip = view.documentView.enclosingScrollView.contentView;
    [popover showNoteForReading:below inView:view];
    NSPoint origin = clip.bounds.origin;
    [clip setBoundsOrigin:NSMakePoint(origin.x + 0.01, origin.y)];
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:clip];
    Check(popover.shown, @"a note being read stays when nothing is seen to move");
    [clip setBoundsOrigin:NSMakePoint(origin.x, origin.y + 17)];
    Check(!popover.shown, @"a note being read closes when the page is scrolled");
    [clip setBoundsOrigin:origin];
    [view removeFromSuperview];
    [popover showNoteForReading:below inView:view];
    Check(!popover.shown, @"a view without a window opens no note");
    [window.contentView addSubview:view];
    [view layoutDocumentView];
    [popover showForAnnotation:below inView:view relativeToView:view];
    view.scaleFactor = 1.5;
    Check(popover.shown, @"a note being written stays");
    [popover finishWithReason:TSAnnotationTextFinishCancel];
    view.scaleFactor = 1;
    [popover showNoteForReading:[page.annotations lastObject] inView:view];
    Check(!popover.shown, @"only a note is read there");

    // Writing: the plain text, without the styled text another app left, and nothing about an alignment.
    NSTextAlignment alignment = below.alignment;
    [popover showForAnnotation:below inView:view relativeToView:view];
    Check(popover.shown && !popover.readOnly && popover.textView.editable && !popover.okButton.hidden && popover.alignmentControl.hidden, @"a note is written without an alignment");
    popover.textView.string = @"new text";
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    Check([below.contents isEqualToString:@"new text"] && below.alignment == alignment, @"the text is written, the alignment is not");
    // A note of another app, which has its text twice: plain and with a style.
    NSArray<NSString *> *objects = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R]/Count 1>>",
                                    @"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Annots[4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R]>>",
                                    @"<</Type/Annot/Subtype/Text/Rect[100 500 124 524]/T(Uwe)/Contents(old)/RC(<body><p>old</p></body>)>>",
                                    // Another of the same text and author, without a style.
                                    @"<</Type/Annot/Subtype/Text/Rect[300 500 324 524]/T(Uwe)/Contents(old)>>",
                                    // Two that cannot be told apart, with a style each.
                                    @"<</Type/Annot/Subtype/Text/Rect[400 500 424 524]/T(Uwe)/Contents(same)/RC(<body><p>one</p></body>)>>",
                                    @"<</Type/Annot/Subtype/Text/Rect[400 500 424 524]/T(Uwe)/Contents(same)/RC(<body><p>two</p></body>)>>",
                                    // Two at one place with a name each, and two with an icon of another size.
                                    @"<</Type/Annot/Subtype/Text/Rect[200 300 224 324]/T(Uwe)/Contents(named)/NM(C)/RC(<body><p>c</p></body>)>>",
                                    @"<</Type/Annot/Subtype/Text/Rect[200 300 224 324]/T(Uwe)/Contents(named)/NM(D)/RC(<body><p>d</p></body>)>>",
                                    @"<</Type/Annot/Subtype/Text/Rect[50 200 70 220]/T(Uwe)/Contents(small)/RC(<body><p>e</p></body>)>>",
                                    @"<</Type/Annot/Subtype/Text/Rect[150 200 170 220]/T(Uwe)/Contents(small)/RC(<body><p>f</p></body>)>>"];
    NSString *(^pdfOf)(NSArray<NSString *> *) = ^NSString *(NSArray<NSString *> *parts) {
        NSMutableString *written = [NSMutableString stringWithString:@"%PDF-1.7\n"], *table = [NSMutableString string];
        for (NSUInteger i = 0; i < parts.count; i++) {
            [table appendFormat:@"%010lu 00000 n \n", (unsigned long)written.length];
            [written appendFormat:@"%lu 0 obj\n%@\nendobj\n", (unsigned long)i + 1, parts[i]];
        }
        NSUInteger at = written.length;
        [written appendFormat:@"xref\n0 %lu\n0000000000 65535 f \n%@trailer\n<</Size %lu/Root 1 0 R>>\nstartxref\n%lu\n%%%%EOF\n",
         (unsigned long)parts.count + 1, table, (unsigned long)parts.count + 1, (unsigned long)at];
        return written;
    };
    NSString *file = pdfOf(objects);
    PDFDocument *foreign = [[PDFDocument alloc] initWithData:[file dataUsingEncoding:NSISOLatin1StringEncoding]];
    view.document = foreign;
    view->undo = [NSUndoManager new];
    PDFAnnotation *theirs = [foreign pageAtIndex:0].annotations.firstObject;
    BOOL (^styled)(void) = ^BOOL { return [[[NSString alloc] initWithData:foreign.dataRepresentation encoding:NSISOLatin1StringEncoding] containsString:@"/RC"]; };
    Check([theirs.contents isEqualToString:@"old"] && styled(), @"the note of another app has a styled text");
    NSUInteger (^styles)(void) = ^NSUInteger { return [[[NSString alloc] initWithData:foreign.dataRepresentation encoding:NSISOLatin1StringEncoding] componentsSeparatedByString:@"/RC"].count - 1; };
    PDFAnnotation *twin = [foreign pageAtIndex:0].annotations[1];
    [popover showForAnnotation:twin inView:view relativeToView:view];
    popover.textView.string = @"other";
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    [view->undo undo];
    Check(twin != theirs && [twin.contents isEqualToString:@"old"] && styles() == 7 && !TSAnnotationIsDirty(foreign), @"Undo gives a note no styled text of another");
    NSArray<PDFAnnotation *> *all = [[foreign pageAtIndex:0].annotations copy];
    BOOL (^has)(NSString *) = ^BOOL(NSString *text) { return [[[NSString alloc] initWithData:foreign.dataRepresentation encoding:NSISOLatin1StringEncoding] containsString:[NSString stringWithFormat:@"<p>%@</p>", text]]; };
    void (^write)(PDFAnnotation *) = ^(PDFAnnotation *annotation) {
        [popover showForAnnotation:annotation inView:view relativeToView:view];
        popover.textView.string = @"other";
        [popover finishWithReason:TSAnnotationTextFinishCommit];
    };
    write(all[5]);
    Check(has(@"c") && !has(@"d"), @"the styled text of the note written goes, not that of the other at its place");
    [view->undo undo];
    Check(has(@"c") && has(@"d") && !TSAnnotationIsDirty(foreign), @"each of two at one place gets its own styled text back");
    write(all[7]);
    Check(has(@"e") && !has(@"f"), @"only the note written loses its styled text");
    [view->undo undo];
    Check(has(@"e") && has(@"f") && !TSAnnotationIsDirty(foreign), @"a note is known by its corner, whatever the size of its icon");
    // The first is moved onto the other before it is written.
    NSRect was = all[6].bounds;
    (void)[TSAnnotationLook lookOfAnnotation:all[6]];
    all[6].bounds = all[7].bounds;
    write(all[6]);
    [view->undo undo];
    all[6].bounds = was;
    Check(has(@"e") && has(@"f") && !TSAnnotationIsDirty(foreign), @"a note is known by where it was in the PDF");
    // Of two that are alike, each has its own: also after the other is gone and the PDF is saved.
    write(all[3]);
    Check(has(@"one") && !has(@"two"), @"the second of two alike loses its own styled text");
    [view->undo undo];
    Check(has(@"one") && has(@"two") && !TSAnnotationIsDirty(foreign), @"and gets it back");
    [[foreign pageAtIndex:0] removeAnnotation:all[2]];
    TSAnnotationNoteEdit(foreign);
    TSAnnotationNoteFullSave(foreign, TSAnnotationEditGeneration(foreign));
    write(all[3]);
    [view->undo undo];
    Check(!has(@"one") && has(@"two") && !TSAnnotationIsDirty(foreign), @"also when the other is gone");
    // A new note where another app's is has no styled text to lose.
    PDFAnnotation *added = [[PDFAnnotation alloc] initWithBounds:all[7].bounds forType:PDFAnnotationSubtypeText withProperties:nil];
    added.contents = @"small";
    added.userName = @"Uwe";
    [[foreign pageAtIndex:0] addAnnotation:added];
    NSUInteger before = styles();
    write(added);
    [view->undo undo];
    Check(styles() == before && !TSAnnotationIsDirty(foreign), @"a new note takes no styled text of another");
    [[foreign pageAtIndex:0] removeAnnotation:added];
    // One moved before its page was read is found too; what is lost is not counted as saved.
    PDFDocument *again = [[PDFDocument alloc] initWithData:[file dataUsingEncoding:NSISOLatin1StringEncoding]];
    view.document = again;
    PDFAnnotation *moved = [again pageAtIndex:0].annotations[7];
    moved.bounds = NSOffsetRect(moved.bounds, 0, 90);
    write(moved);
    [view->undo undo];
    Check([[[NSString alloc] initWithData:again.dataRepresentation encoding:NSISOLatin1StringEncoding] componentsSeparatedByString:@"/RC"].count == 8 && !TSAnnotationIsDirty(again), @"a note moved before is found");
    NSUInteger earlier = TSAnnotationContent(again), started = TSAnnotationEditGeneration(again);
    TSAnnotationNoteLoss(again);
    TSAnnotationNoteEdit(again);
    TSAnnotationRestoreContent(again, earlier);
    TSAnnotationNoteFullSave(again, started);
    Check(TSAnnotationIsDirty(again) && !TSAnnotationMayDiscard(again, TSAnnotationTokenNone), @"what Undo cannot bring back is not counted as saved");
    TSAnnotationNoteFullSave(again, TSAnnotationEditGeneration(again));
    Check(!TSAnnotationIsDirty(again), @"until it is saved");
    // Three alike, closer than the place is told, one of them with a text PDFKit does not read; and a text of the page.
    PDFDocument *(^changed)(NSDictionary<NSNumber *, NSArray<NSString *> *> *) = ^PDFDocument *(NSDictionary<NSNumber *, NSArray<NSString *> *> *changes) {
        NSMutableArray<NSString *> *parts = [objects mutableCopy];
        for (NSNumber *at in changes)
            parts[at.unsignedIntegerValue] = [parts[at.unsignedIntegerValue] stringByReplacingOccurrencesOfString:changes[at][0] withString:changes[at][1]];
        [parts addObject:@"<</Length 4>>\nstream\nsame\nendstream"];
        PDFDocument *made = [[PDFDocument alloc] initWithData:[pdfOf(parts) dataUsingEncoding:NSISOLatin1StringEncoding]];
        view.document = made;
        return made;
    };
    BOOL (^kept)(PDFDocument *, NSUInteger) = ^BOOL(PDFDocument *document, NSUInteger index) {
        NSString *(^texts)(void) = ^NSString * {
            NSMutableString *all = [NSMutableString string];
            PDFDocument *read = [[PDFDocument alloc] initWithData:document.dataRepresentation];
            CGPDFArrayRef annotations = NULL;
            CGPDFDictionaryGetArray(CGPDFPageGetDictionary([read pageAtIndex:0].pageRef), "Annots", &annotations);
            for (size_t i = 0; i < CGPDFArrayGetCount(annotations); i++) {
                CGPDFDictionaryRef each = NULL;
                CGPDFStringRef text = NULL;
                BOOL has = CGPDFArrayGetDictionary(annotations, i, &each) && CGPDFDictionaryGetString(each, "RC", &text);
                [all appendFormat:@"%@|", has ? CFBridgingRelease(CGPDFStringCopyTextString(text)) : @"-"];
            }
            return all;
        };
        NSString *first = texts();
        write([document pageAtIndex:0].annotations[index]);
        [view->undo undo];
        return [first isEqualToString:texts()];
    };
    NSDictionary *close = @{@4: @[@"300 500 324 524", @"400.008 500 424.008 524"], @5: @[@"/Contents(same)", @"/Contents 12 0 R"], @6: @[@"400 500 424 524", @"400.016 500 424.016 524"]};
    for (NSUInteger i = 1; i < 4; i++) {
        PDFDocument *near = changed(close);
        Check(kept(near, i) && !TSAnnotationIsDirty(near), @"notes close to each other keep their own styled texts");
    }
    PDFDocument *words = changed(@{@8: @[@"/Subtype/Text", @"/DA(/Helvetica 12 Tf 0 g)/Subtype/FreeText"]});
    Check(kept(words, 5) && !TSAnnotationIsDirty(words), @"a text of the page gets its styled text back");
    // One that PDFKit does not have: the others are not known by their order.
    PDFDocument *fewer = changed(@{@3: @[@"/Rect[100 500 124 524]", @""]});
    Check([fewer pageAtIndex:0].annotations.count == 7, @"a note without a place is not there");
    Check(kept(fewer, [fewer pageAtIndex:0].annotations.count - 1) && !TSAnnotationIsDirty(fewer), @"one alone at its place is known");
    Check(!kept(fewer, [fewer pageAtIndex:0].annotations.count - 5) && TSAnnotationIsDirty(fewer), @"one of two at a place is not, and the PDF is not as it was saved");
    view.document = foreign;
    for (PDFAnnotation *each in [all subarrayWithRange:NSMakeRange(2, 6)]) [[foreign pageAtIndex:0] removeAnnotation:each];
    [popover showForAnnotation:theirs inView:view relativeToView:view];
    popover.textView.string = @"new";
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    Check([theirs.contents isEqualToString:@"new"] && [theirs.userName isEqualToString:@"Uwe"] && !styled(), @"its old styled text goes, its author stays");
    // Undo gives the note back as it was, Redo as it was written.
    [view->undo undo];
    Check([theirs.contents isEqualToString:@"old"] && styled(), @"Undo brings the styled text back");
    [view->undo redo];
    Check([theirs.contents isEqualToString:@"new"] && !styled(), @"Redo takes it off");
    view.document = pdf;
    PDFAnnotation *text = Make(page, PDFAnnotationSubtypeFreeText, NSMakeRect(50, 100, 80, 20), @"T");
    [popover showForAnnotation:text inView:view relativeToView:view];
    Check(!popover.alignmentControl.hidden && ![popover.textView.font.fontName isEqualToString:@"Courier"], @"a text of the page keeps its alignment and the system's font");
    [popover finishWithReason:TSAnnotationTextFinishCancel];

    // Commented highlights of another application: PDFKit of macOS 27 puts an icon at the corner of each.
    if (@available(macOS 27.0, *)) {
    NSString *(^mark)(NSString *, NSString *, NSInteger, double, double, NSString *) = ^(NSString *kind, NSString *flags, NSInteger right, double low, double high, NSString *rest) {
        return [NSString stringWithFormat:@"<</Type/Annot/Subtype/%@/F %@/Rect[50 %g %ld %g]/QuadPoints[50 %g %ld %g 50 %g %ld %g]/T(Uwe)%@>>", kind, flags, low, (long)right, high, high, (long)right, high, low, (long)right, low, rest];
    };
    NSArray<NSString *> *parts = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R]/Count 1>>",
                                   @"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<<>>/Contents 13 0 R/Annots[4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R 12 0 R]>>",
                                   mark(@"Highlight", @"4", 200, 300, 312, @"/Contents(first)/RC(<body><p>first</p></body>)"),
                                   mark(@"Underline", @"4", 195, 290, 302, @"/Contents(second)"),
                                   mark(@"Highlight", @"4", 200, 200, 212, @""),
                                   @"<</Type/Annot/Subtype/Square/F 4/Rect[300 200 400 212]/T(Uwe)/Contents(square)>>",
                                   mark(@"StrikeOut", @"4", 200, 100, 112, @"/Contents(under)"),
                                   mark(@"StrikeOut", @"4", 200, 100.3, 112.3, @"/Contents(over)"),
                                   mark(@"Highlight", @"4", 200, 500, 512, @"/Contents()"),
                                   mark(@"Highlight", @"6", 200, 400, 412, @"/Contents(hidden)"),
                                   mark(@"Underline", @"4", 195, 390, 402, @"/Contents(near)"),
                                   @"<</Length 1>>\nstream\nq\nendstream"];
    PDFDocument *marked = [[PDFDocument alloc] initWithData:[pdfOf(parts) dataUsingEncoding:NSISOLatin1StringEncoding]];
    __block PDFPage *sheet = nil;
    NSArray<NSImageView *> *(^iconsIn)(void) = ^NSArray<NSImageView *> * {
        NSMutableArray<NSImageView *> *found = [NSMutableArray array];
        NSMutableArray<NSView *> *left = [NSMutableArray arrayWithObject:view.documentView];
        while (left.count) {
            NSView *each = left.firstObject;
            [left removeObjectAtIndex:0];
            if ([each isKindOfClass:NSImageView.class] && [NSBundle bundleForClass:each.class] == [NSBundle bundleForClass:PDFView.class]) [found addObject:(NSImageView *)each];
            [left addObjectsFromArray:each.subviews];
        }
        return found;
    };
    void (^show)(PDFDocument *) = ^(PDFDocument *document) {
        view.document = document; view.autoScales = NO; view.displayMode = kPDFDisplaySinglePage; view.scaleFactor = 1; [view layoutDocumentView];
        sheet = [document pageAtIndex:0];
        for (NSInteger i = 0; i < 100 && iconsIn().count == 0; i++) {
            [view cacheDisplayInRect:view.bounds toBitmapImageRep:[view bitmapImageRepForCachingDisplayInRect:view.bounds]];
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        }
    };
    NSView *(^hitAt)(NSPoint) = ^NSView *(NSPoint at) { return [view hitTest:[view convertPoint:[view convertPoint:at fromPage:sheet] toView:view.superview]]; };
    view->_editMode = NO; view->_activeAnnotation = nil; view->undo = [NSUndoManager new];
    owner.open = nil;
    show(marked);
    __block NSArray<PDFAnnotation *> *marks = [sheet.annotations copy];
    Check(marks.count == 9 && iconsIn().count == 7, [NSString stringWithFormat:@"PDFKit has an icon for each comment, not for the others (%lu of %lu)", (unsigned long)iconsIn().count, (unsigned long)marks.count]);
    BOOL (^opens)(NSPoint, NSUInteger) = ^BOOL(NSPoint at, NSUInteger index) {
        NSUInteger earlier = owner.read.count;
        return hitAt(at) == view && Click(view, sheet, at, at, 0) && owner.read.count == earlier + 1 && owner.read.lastObject == marks[index];
    };
    NSPoint firstIcon = NSMakePoint(214, 326), secondIcon = NSMakePoint(200, 308);
    Check(opens(firstIcon, 0), @"a click on the icon of a commented highlight reads its text here, not in PDFKit's view");
    Check(opens(secondIcon, 1), @"the icon on the line above is that of the line below");
    Check(opens(NSMakePoint(210, 129.94), 5), @"of two almost at one place, the one on top");
    Check(opens(NSMakePoint(210, 522), 6), @"the icon of an empty comment is not PDFKit's either");
    Check(opens(NSMakePoint(214, 426), 7) && opens(NSMakePoint(200, 408), 8), @"the icon PDFKit has of a hidden comment is not taken for that of another");
    count = owner.read.count;
    Check(Click(view, sheet, firstIcon, NSMakePoint(200, 408), 0) && owner.read.count == count, @"released on another icon, it stays closed");
    Check(!Click(view, sheet, NSMakePoint(100, 306), NSMakePoint(100, 306), 0) && owner.read.count == count, @"a click on the highlighted text is the PDF's");
    // An image of TeXShop's own over the page, as in a preview of a link, also beside an icon.
    NSImageView *own = [[NSImageView alloc] initWithFrame:[view convertRect:[view convertRect:NSMakeRect(202, 314, 60, 60) fromPage:sheet] toView:view.documentView]];
    own.image = [NSImage imageWithSize:NSMakeSize(60, 60) flipped:NO drawingHandler:^BOOL(NSRect rect) { [NSColor.blackColor set]; NSRectFill(rect); return YES; }];
    [view.documentView addSubview:own];
    Check(hitAt(NSMakePoint(230, 340)) == own && hitAt(firstIcon) == own, @"other images keep their clicks");
    [own removeFromSuperview];
    // PDFKit leaves the icon where it was when the annotation is moved.
    NSRect place = marks[0].bounds;
    marks[0].bounds = NSOffsetRect(place, 0, 60);
    Check(opens(firstIcon, 0), @"the icon of a comment that was moved is still its own");
    marks[0].bounds = place;
    // Read at the icon, written as a note is: known as unsaved, undone with its styled text.
    [popover showNoteForReading:marks[0] inView:view];
    Check(popover.shown && popover.readOnly && [popover.textView.string isEqualToString:@"first"] && [popover.textView.font.fontName isEqualToString:@"Courier"], @"a comment is read in the style of notes");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    NSRect icon = [TSAnnotationTextPopover iconPlaceOf:marks[0]];
    Check(NSPointInRect(firstIcon, icon) && !NSIntersectsRect(icon, marks[0].bounds), @"the text opens at the icon");
    Check(![TSAnnotationTextPopover canEditAnnotation:marks[2]] && ![TSAnnotationTextPopover canEditAnnotation:marks[3]], @"without a comment there is no text to write");
    view->_editMode = YES;
    NSInteger edits = owner.edits;
    Check(Click(view, sheet, NSMakePoint(210, 129.94), NSMakePoint(210, 129.94), 0) && owner.edits == edits + 1 && view->_activeAnnotation == marks[5], @"in edit mode a click on the icon writes the comment it belongs to");
    Check(!Click(view, sheet, NSMakePoint(214, 426), NSMakePoint(214, 426), 0) && hitAt(NSMakePoint(214, 426)) == view && owner.edits == edits + 1, @"a hidden comment is not written, nor is PDFKit's view opened");
    NSString *(^saved)(void) = ^NSString * { return [[NSString alloc] initWithData:marked.dataRepresentation encoding:NSISOLatin1StringEncoding]; };
    Check([TSAnnotationTextPopover canEditAnnotation:marks[0]] && !TSAnnotationIsDirty(marked) && [saved() containsString:@"/RC"], @"a comment can be written");
    [popover showForAnnotation:marks[0] inView:view relativeToView:view];
    Check(popover.alignmentControl.hidden && !popover.readOnly, @"a comment has no alignment");
    popover.textView.string = @"answer";
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    Check([marks[0].contents isEqualToString:@"answer"] && TSAnnotationIsDirty(marked) && ![saved() containsString:@"/RC"], @"a comment written makes the PDF unsaved");
    [view->undo undo];
    Check([marks[0].contents isEqualToString:@"first"] && !TSAnnotationIsDirty(marked) && [saved() containsString:@"/RC"], @"Undo brings the comment back");
    [popover showForAnnotation:marks[0] inView:view relativeToView:view];
    popover.textView.string = @"";
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    view->_editMode = NO;
    Check(marks[0].contents.length == 0 && opens(firstIcon, 0) && [TSAnnotationTextPopover canEditAnnotation:marks[0]], @"the icon PDFKit leaves of a comment whose text was deleted opens nothing of PDFKit's");
    [view->undo undo];
    // Another number of icons than of comments: only one alone at its place is known.
    marks[2].contents = @"later";
    Check(iconsIn().count == 7, @"PDFKit has no icon of a comment added later");
    count = owner.read.count;
    Check(opens(firstIcon, 0) && !Click(view, sheet, NSMakePoint(210, 129.94), NSMakePoint(210, 129.94), 0) && hitAt(NSMakePoint(210, 129.94)) == view && owner.read.count == count + 1, @"where the comment cannot be told, none is opened");
    marks[2].bounds = NSOffsetRect(marks[2].bounds, 0, 100);
    count = owner.read.count;
    Click(view, sheet, firstIcon, firstIcon, 0);
    Check(owner.read.count == count, @"an icon where two comments could have one opens none");
    // As Acrobat writes them, with a popup each: PDFKit has two icons of one, at its first line.
    NSString *(^popup)(NSInteger, double) = ^(NSInteger parent, double low) {
        return [NSString stringWithFormat:@"<</Type/Annot/Subtype/Popup/F 28/Rect[400 %g 580 %g]/Parent %ld 0 R/Open false>>", low, low + 100, (long)parent];
    };
    NSArray<NSString *> *withPopups = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R]/Count 1>>",
                                        @"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<<>>/Contents 12 0 R/Annots[4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R]>>",
                                        @"<</Type/Annot/Subtype/Highlight/F 4/Rect[45 645 205 667]/QuadPoints[50 662 200 662 50 650 200 650]/T(Uwe)/Contents(wide)/Popup 5 0 R>>", popup(4, 645),
                                        @"<</Type/Annot/Subtype/Highlight/F 4/Rect[50 535 400 562]/QuadPoints[250 562 300 562 250 550 300 550 50 547 400 547 50 535 400 535]/T(Uwe)/Contents(lines)/Popup 7 0 R>>", popup(6, 535),
                                        mark(@"Underline", @"4", 200, 450, 462, @"/Popup 9 0 R"), popup(8, 450),
                                        mark(@"StrikeOut", @"4", 200, 400, 412, @"/Contents(last)"),
                                        mark(@"StrikeOut", @"4", 607, 300, 312, @"/Contents(edge)"),
                                        @"<</Length 1>>\nstream\nq\nendstream"];
    show([[PDFDocument alloc] initWithData:[pdfOf(withPopups) dataUsingEncoding:NSISOLatin1StringEncoding]]);
    marks = [sheet.annotations copy];
    Check(marks.count == 8 && iconsIn().count == 7, [NSString stringWithFormat:@"one icon for a text, one for a popup (%lu of %lu)", (unsigned long)iconsIn().count, (unsigned long)marks.count]);
    Check(opens(NSMakePoint(210, 672), 0), @"with a popup, a larger rectangle than the highlighted text");
    Check(opens(NSMakePoint(310, 572), 2), @"with a popup, more than one line: the icon is at the first");
    Check(opens(NSMakePoint(210, 472), 4), @"a popup without a text");
    Check(opens(NSMakePoint(210, 422), 6), @"the comments after those with popups are their own");
    Check(opens(NSMakePoint(611, 322), 7), @"an icon beyond the edge of the page");
    NSArray<NSImageView *> *shown = iconsIn();
    for (NSUInteger i = 0; i < 2; i++) {
        PDFAnnotation *each = marks[2 * i];
        NSRect at = [view convertRect:[shown[2 * i] convertRect:shown[2 * i].bounds toView:view] toPage:sheet], place = [TSAnnotationTextPopover iconPlaceOf:each];
        Check(hypot(NSMinX(at) - NSMinX(place), NSMinY(at) - NSMinY(place)) < 1, @"the text opens where the icon is");
    }
    marks[0].bounds = NSOffsetRect(marks[0].bounds, 0, 60);
    Check(opens(NSMakePoint(210, 672), 0), @"a popup without a text counts once: the order tells");
    // The popups after all the comments, or before them in another order.
    for (NSString *order in @[@"4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R", @"9 0 R 8 0 R 7 0 R 4 0 R 5 0 R 6 0 R", @"8 0 R 4 0 R 9 0 R 5 0 R 6 0 R 7 0 R"]) {
        NSString *(^withPopup)(NSString *, double, NSInteger) = ^(NSString *text, double low, NSInteger number) {
            return mark(@"Highlight", @"4", 200, low, low + 12, [NSString stringWithFormat:@"/Contents(%@)/Popup %ld 0 R", text, (long)number]);
        };
        NSArray<NSString *> *apart = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R]/Count 1>>",
                                       [NSString stringWithFormat:@"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<<>>/Contents 10 0 R/Annots[%@]>>", order],
                                       withPopup(@"one", 600, 7), withPopup(@"two", 500, 8), withPopup(@"three", 400, 9), popup(4, 600), popup(5, 500), popup(6, 400),
                                       @"<</Length 1>>\nstream\nq\nendstream"];
        show([[PDFDocument alloc] initWithData:[pdfOf(apart) dataUsingEncoding:NSISOLatin1StringEncoding]]);
        marks = [sheet.annotations copy];
        Check(iconsIn().count == 6, @"two icons for each");
        for (NSString *text in @[@"one", @"two", @"three"]) {
            NSUInteger index = [marks indexOfObjectPassingTest:^BOOL(PDFAnnotation *each, NSUInteger i, BOOL *stop) { return [each.type isEqualToString:@"Highlight"] && [each.contents isEqualToString:text]; }];
            Check(opens(NSMakePoint(210, marks[index].bounds.origin.y + 22), index), [NSString stringWithFormat:@"popups apart from their comments (%@): %@", order, text]);
        }
    }
    // A first text, deleting and Undo: the icons go on being those of their own comments.
    void (^settle)(void) = ^{
        for (NSInteger i = 0; i < 3; i++) {
            [view cacheDisplayInRect:view.bounds toBitmapImageRep:[view bitmapImageRepForCachingDisplayInRect:view.bounds]];
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        }
    };
    void (^write)(PDFAnnotation *, NSString *) = ^(PDFAnnotation *comment, NSString *text) {
        [popover showForAnnotation:comment inView:view relativeToView:view];
        popover.textView.string = text;
        [popover finishWithReason:TSAnnotationTextFinishCommit];
        settle();
    };
    NSArray<NSString *> *first = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R]/Count 1>>",
                                   @"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<<>>/Contents 10 0 R/Annots[4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R]>>",
                                   mark(@"StrikeOut", @"4", 200, 300, 312, @"/Popup 5 0 R"), popup(4, 300),
                                   mark(@"Underline", @"4", 200, 400, 412, @"/Contents(C)"),
                                   mark(@"Highlight", @"4", 200, 500, 512, @"/Popup 8 0 R"), popup(7, 500),
                                   mark(@"Underline", @"4", 202, 300, 312, @"/Contents(B)"),
                                   @"<</Length 1>>\nstream\nq\nendstream"];
    for (NSInteger way = 0; way < 2; way++) {
        show([[PDFDocument alloc] initWithData:[pdfOf(first) dataUsingEncoding:NSISOLatin1StringEncoding]]);
        view->undo = [NSUndoManager new];
        view->undo.groupsByEvent = NO;
        marks = [sheet.annotations copy];
        NSPoint a = NSMakePoint(203, 322), b = NSMakePoint(219, 322), c = NSMakePoint(210, 422), d = NSMakePoint(210, 522);
        void (^all)(NSString *) = ^(NSString *when) {
            Check(iconsIn().count == [TSAnnotationTextPopover commentsOfIconsOnPage:sheet].count, [NSString stringWithFormat:@"%@: as many icons as told", when]);
            Check(opens(a, 0) && opens(c, 2) && opens(d, 3) && opens(b, 5), [NSString stringWithFormat:@"%@: each icon opens its own comment", when]);
        };
        all(@"opened");
        [view->undo beginUndoGrouping]; write(marks[0], @"first"); [view->undo endUndoGrouping];
        all(@"a first text");
        if (way == 1) {
            NSArray<PDFAnnotation *> *order = [sheet.annotations copy];
            [sheet removeAnnotation:marks[1]]; [sheet removeAnnotation:marks[0]];
            TSAnnotationArrangePage(sheet, order);
            settle();
            all(@"deleted and brought back");
        }
        [view->undo undo]; settle();
        Check(marks[0].contents == nil, @"Undo takes the first text away");
        all(@"the first text undone");
        [view->undo beginUndoGrouping]; write(marks[3], @"second"); [view->undo endUndoGrouping];
        all(@"the first text of another");
        [view->undo undo]; settle(); [view->undo redo]; settle();
        all(@"undone and done again");
    }
    // Put on the page again, as in a split Preview, also with the popups before their comments and
    // while the mouse is down.
    for (NSString *order in @[@"4 0 R 5 0 R 6 0 R 7 0 R", @"6 0 R 7 0 R 4 0 R 5 0 R", @"4 0 R 6 0 R 5 0 R 7 0 R"]) {
        NSArray<NSString *> *close = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R]/Count 1>>",
                                       [NSString stringWithFormat:@"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<<>>/Contents 8 0 R/Annots[%@]>>", order],
                                       mark(@"Highlight", @"4", 200, 300, 312, @"/Contents(A)/Popup 6 0 R"), mark(@"Underline", @"4", 202, 300, 312, @"/Contents(B)/Popup 7 0 R"),
                                       popup(4, 300), popup(5, 300), @"<</Length 1>>\nstream\nq\nendstream"];
        show([[PDFDocument alloc] initWithData:[pdfOf(close) dataUsingEncoding:NSISOLatin1StringEncoding]]);
        marks = [sheet.annotations copy];
        NSUInteger one = [marks indexOfObjectPassingTest:^BOOL(PDFAnnotation *each, NSUInteger i, BOOL *stop) { return [each.type isEqualToString:@"Highlight"]; }];
        NSUInteger other = [marks indexOfObjectPassingTest:^BOOL(PDFAnnotation *each, NSUInteger i, BOOL *stop) { return [each.type isEqualToString:@"Underline"]; }];
        for (NSInteger i = 0; i < 3; i++) {
            TSAnnotationPutOnPageAgain(marks[i == 1 ? other : one]);
            settle();
            Check([sheet.annotations isEqualToArray:marks] && iconsIn().count == 4, [NSString stringWithFormat:@"put again (%@): the same annotations and icons (%lu)", order, (unsigned long)iconsIn().count]);
            Check(opens(NSMakePoint(203, 322), one) && opens(NSMakePoint(219, 322), other), [NSString stringWithFormat:@"put again (%@): each icon opens its own comment", order]);
        }
        NSPoint at = [view convertPoint:[view convertPoint:NSMakePoint(219, 322) fromPage:sheet] toView:nil];
        NSEvent *(^press)(NSEventType) = ^(NSEventType type) { return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1]; };
        NSArray<NSImageView *> *old = iconsIn();
        count = owner.read.count;
        [view noteMouseDown:press(NSEventTypeLeftMouseDown)];
        TSAnnotationPutOnPageAgain(marks[one]);
        settle();
        [view noteMouseUp:press(NSEventTypeLeftMouseUp)];
        Check(![[NSSet setWithArray:old] intersectsSet:[NSSet setWithArray:iconsIn()]] && owner.read.count == count + 1 && owner.read.lastObject == marks[other], @"an icon made again while the mouse is down is still that of its comment");
    }
    // A first text of a note leaves the icons alone, also that of a comment that was moved.
    show([[PDFDocument alloc] initWithData:[pdfOf(first) dataUsingEncoding:NSISOLatin1StringEncoding]]);
    marks = [sheet.annotations copy];
    view->undo = [NSUndoManager new];
    PDFAnnotation *emptyNote = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, 200, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
    [sheet addAnnotation:emptyNote];
    TSAnnotationArrangePage(sheet, [@[emptyNote] arrayByAddingObjectsFromArray:marks]);
    marks[2].bounds = NSOffsetRect(marks[2].bounds, 40, 0);
    settle();
    Check(emptyNote.contents == nil, @"a note without a text");
    NSArray<NSImageView *> *iconsBefore = iconsIn();
    write(emptyNote, @"note");
    Check([emptyNote.contents isEqualToString:@"note"] && [iconsIn() isEqualToArray:iconsBefore], @"a first text of a note leaves the icons alone");
    // As many icons as told, but not of the same comments: neither is sure.
    show([[PDFDocument alloc] initWithData:[pdfOf(first) dataUsingEncoding:NSISOLatin1StringEncoding]]);
    marks = [sheet.annotations copy];
    marks[3].contents = @"icon not made";
    [sheet removeAnnotation:marks[5]];
    settle();
    [iconsIn().lastObject.superview addSubview:[[iconsIn().firstObject.class alloc] initWithFrame:iconsIn().firstObject.frame] positioned:NSWindowBelow relativeTo:iconsIn().firstObject];
    count = owner.read.count;
    Click(view, sheet, NSMakePoint(210, 422), NSMakePoint(210, 422), 0);
    Check(iconsIn().count == [TSAnnotationTextPopover commentsOfIconsOnPage:sheet].count, @"as many icons as told, of other comments");
    Check(owner.read.count == count || owner.read.lastObject == marks[2], @"the order against the place opens no other comment");
    // Moved beside the icon of another: with as many icons as expected the order tells, else none is opened.
    NSArray<NSString *> *beside = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R]/Count 1>>",
                                    @"<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 360]/Resources<<>>/Contents 8 0 R/Annots[4 0 R 5 0 R 6 0 R 7 0 R]>>",
                                    @"<</Type/Annot/Subtype/StrikeOut/F 4/Rect[50 110 160 122]/QuadPoints[50 122 160 122 50 110 160 110]/T(Uwe)/Contents(A)/Popup 5 0 R>>", popup(4, 110),
                                    @"<</Type/Annot/Subtype/Underline/F 4/Rect[130 110 162 122]/QuadPoints[130 122 162 122 130 110 162 110]/T(Uwe)/Contents(B)>>",
                                    @"<</Type/Annot/Subtype/Highlight/F 4/Rect[50 300 100 312]/QuadPoints[50 312 100 312 50 300 100 300]/T(Uwe)>>",
                                    @"<</Length 1>>\nstream\nq\nendstream"];
    show([[PDFDocument alloc] initWithData:[pdfOf(beside) dataUsingEncoding:NSISOLatin1StringEncoding]]);
    marks = [sheet.annotations copy];
    marks[0].bounds = NSOffsetRect(marks[0].bounds, -40, 0);
    Check(iconsIn().count == 3 && opens(NSMakePoint(163, 131), 0) && opens(NSMakePoint(179.5, 131), 2), @"moved away from beside another, each icon is still its own");
    marks[3].contents = @"later";
    count = owner.read.count;
    Click(view, sheet, NSMakePoint(163, 131), NSMakePoint(163, 131), 0);
    Check(owner.read.count == count, @"by place alone, the icon left there is not that of the other");
    // Icons at the edge of a page, whose middle is nearer to the next one.
    NSArray<NSString *> *two = @[@"<</Type/Catalog/Pages 2 0 R>>", @"<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2>>",
                                 @"<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 360]/Resources<<>>/Contents 7 0 R/Annots[5 0 R]>>",
                                 @"<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 360]/Resources<<>>/Contents 7 0 R/Annots[6 0 R]>>",
                                 @"<</Type/Annot/Subtype/Underline/F 4/Rect[50 130 120 142]/QuadPoints[50 142 120 142 50 130 120 130]/T(Uwe)/Contents(first page)>>",
                                 @"<</Type/Annot/Subtype/Highlight/F 4/Rect[50 343 180 355]/QuadPoints[50 355 180 355 50 343 180 343]/T(Uwe)/Contents(second page)>>",
                                 @"<</Length 1>>\nstream\nq\nendstream"];
    PDFDocument *pages = [[PDFDocument alloc] initWithData:[pdfOf(two) dataUsingEncoding:NSISOLatin1StringEncoding]];
    view.document = pages; view.displayMode = kPDFDisplaySinglePageContinuous; view.displaysPageBreaks = YES; view.scaleFactor = 1; [view layoutDocumentView];
    for (NSInteger i = 0; i < 100 && iconsIn().count < 2; i++) {
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:[view bitmapImageRepForCachingDisplayInRect:view.bounds]];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    sheet = [pages pageAtIndex:1];
    NSImageView *edge = nil;
    for (NSImageView *each in iconsIn())
        if ([view pageForPoint:[view convertPoint:NSMakePoint(NSMidX(each.superview.bounds), NSMidY(each.superview.bounds)) fromView:each.superview] nearest:YES] == sheet) edge = each;
    Check(iconsIn().count == 2 && [view pageForPoint:[view convertPoint:NSMakePoint(NSMidX(edge.bounds), NSMidY(edge.bounds)) fromView:edge] nearest:YES] != sheet, @"the middle of the icon is nearer to the first page");
    marks = [sheet.annotations copy];
    Check(opens(NSMakePoint(190, 358), 0), @"the icon at the edge is that of its own page");
    } else
        puts("SKIPPED: PDFKit has no icons of comments here");
    if (!failures) puts("PASS annotation notes");
} return failures ? 1 : 0; }
'''

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mutation', choices=sorted(MUTATIONS))
    mutation = parser.parse_args().mutation
    folder_of = ROOT / 'Sources/Preview'
    kit = (folder_of / 'MyPDFKitView-Annotations.m').read_text(encoding='utf-8')
    start = kit.index('- (PDFAnnotation *) noteAtPoint:')
    selectable = kit[kit.index('- (BOOL) annotationCanBeSelected:'):kit.index('- (BOOL) isTextLine:')]
    covers = kit[kit.index('static BOOL TSAnnotationCovers('):kit.index('// The note whose icon is at a point of the view')]
    end = kit.index('\n}\n', kit.index('- (BOOL)noteMouseUp:', start)) + 3
    text = {KIT: kit[start:end], POPOVER: (folder_of / 'TSAnnotationTextPopover.m').read_text(encoding='utf-8')}
    text[HISTORY] = (folder_of / 'TSAnnotationHistory.m').read_text(encoding='utf-8')
    if mutation:
        where, *changes = MUTATIONS[mutation]
        for old, new in zip(changes[::2], changes[1::2]):
            if text[where].count(old) != 1:
                print(f'NOT MADE: {mutation}'); return 2
            text[where] = text[where].replace(old, new)
    with tempfile.TemporaryDirectory() as folder:
        p = pathlib.Path(folder)
        (p / 'main.m').write_text(PROGRAM.replace('@@METHODS@@', text[KIT]).replace('@@COVERS@@', covers).replace('@@SELECTABLE@@', selectable))
        (p / 'TSAnnotationTextPopover.m').write_text(text[POPOVER])
        (p / 'TSAnnotationHistory.m').write_text(text[HISTORY])
        build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-mmacosx-version-min=14.0', '-I', str(folder_of), '-I', str(ROOT / 'Tests'),
                                '-framework', 'Cocoa', '-framework', 'Quartz', str(p / 'main.m'), str(p / 'TSAnnotationTextPopover.m'),
                                str(folder_of / 'TSAnnotationGuard.m'), str(p / 'TSAnnotationHistory.m'), '-o', str(p / 'probe')], capture_output=True, text=True)
        if build.returncode:
            print('BUILD:', build.stderr[-2500:]); return 2
        try:
            result = subprocess.run([str(p / 'probe')], timeout=60, capture_output=True, text=True,
                                    env={'TMPDIR': folder, 'HOME': folder, 'CFFIXED_USER_HOME': folder, 'PATH': '/usr/bin:/bin'})
        except subprocess.TimeoutExpired:
            print('TIMED OUT'); return 2
        print(result.stdout, end=''); print(result.stderr[-800:], end='', file=sys.stderr)
        if result.returncode < 0:
            print(f'CRASHED: signal {-result.returncode}'); return 2
        return min(result.returncode, 1)

if __name__ == '__main__':
    sys.exit(main())
