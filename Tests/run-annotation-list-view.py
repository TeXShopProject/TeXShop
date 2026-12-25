#!/usr/bin/env python3
"""The list of the annotations in the drawer of the Preview (Issue #123), with nothing on screen.

TSAnnotationListViewController.m, TSPreviewDrawerPanes.m and MyPDFKitView-AnnotationList.m run unchanged with the
drawer of the compiled Base TSDocument nib in a window that is never shown. Checked: the outline is shown first and
keeps its views; the list is read only while it is in view; rows, order and search; the selected annotation stays
selected through a change without the Preview moving; choosing a row, also one already selected, brings the annotation
into view, in the part in use, and leaves the PDF, its selection and its unsaved state as they are; an annotation in
view does not move the page; the rows of another PDF replace those of the one before.
--png DIR writes the list in Light and Dark Mode. --mutation NAME breaks a production line, and the checks must fail.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check
from source_tree import include_args, source_file

MUTATIONS = {
    'read-while-hidden': ('TSAnnotationListViewController.m', '        if (list.shown)\n', '        if (YES)\n'),
    'reload-navigates': ('TSAnnotationListViewController.m', '    if (_isPlacingRows)\n        return;\n', ''),
    'selection-lost': ('TSAnnotationListViewController.m', 'return item.annotation == selected;', 'return NO;'),
    'old-rows-stay': ('TSAnnotationListViewController.m', 'name:PDFViewDocumentChangedNotification object:pdfView]', 'name:@"never" object:pdfView]'),
    'always-first-part': ('MyPDFKitView-AnnotationList.m', 'PDFView *active = [self.myDocument annotationTargetView];', 'PDFView *active = self;'),
    'always-moves': ('MyPDFKitView-AnnotationList.m', 'if (![self showsWholeRect:annotation.bounds onPage:page])', 'if (YES)'),
    'never-moves': ('MyPDFKitView-AnnotationList.m', 'if (![self showsWholeRect:annotation.bounds onPage:page])', 'if (NO)'),
    'page-not-told': ('MyPDFKitView-AnnotationList.m', '        [self goToPage:page];\n', ''),
    'both-parts-set-up': ('MyPDFKitView-AnnotationList.m', ' || _searchField == nil', ''),
    'outline-stays': ('TSPreviewDrawerPanes.m', '        view.hidden = shows;\n', '        view.hidden = NO;\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--png')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ['TSAnnotationList.m', 'TSAnnotationListViewController.m', 'TSPreviewDrawerPanes.m', 'MyPDFKitView-AnnotationList.m', 'TSAnnotationGuard.m']
code = {n: source_file(root, n).read_text(encoding='utf-8') for n in names}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    code[name] = replace_counted(code[name], old, new, args.mutation)

STAND_IN = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
@class TSPreviewDrawerPanes, MyPDFKitView;
NS_ASSUME_NONNULL_BEGIN
@interface TSDocument : NSObject
@property (strong, nullable) PDFView *active;
- (nullable PDFView *)annotationTargetView;
@end
@interface MyPDFKitView : PDFView { @public NSDrawer *_drawer; NSSearchField *_searchField; }
@property (weak, nullable) TSDocument *myDocument;
@property (strong, nullable) TSPreviewDrawerPanes *drawerPanes;
@property NSInteger moves;
- (void)keepPinnedLinkPreviewThroughMove;
- (void)showSyncResult:(NSRect)rect onPage:(PDFPage *)page;
@end
@interface MyPDFKitView (AnnotationList)
- (void)setupAnnotationList;
@end
@interface TSFullSplitWindow : NSWindow
- (void)revealSideOfView:(NSView *)view;
@end
NS_ASSUME_NONNULL_END
'''
MAIN = r'''
#import "MyPDFKitView.h"
#import "TestAppKitIsolation.h"
#import "TSPreviewDrawerPanes.h"
#import "TSAnnotationGuard.h"
@implementation TSDocument
- (PDFView *)annotationTargetView { return self.active; }
@end
@implementation TSFullSplitWindow
- (void)revealSideOfView:(NSView *)view {}
@end
@implementation MyPDFKitView
- (void)keepPinnedLinkPreviewThroughMove {}
- (void)showSyncResult:(NSRect)rect onPage:(PDFPage *)page {
    self.moves++;
    // As in the app, only scrolls: PDFKit is not told of the page.
    NSView *pages = self.documentView;
    NSClipView *clip = pages.enclosingScrollView.contentView;
    NSRect place = [pages convertRect:[self convertRect:rect fromPage:page] fromView:self];
    [clip scrollToPoint:NSMakePoint(NSMinX(clip.bounds), pages.flipped ? NSMinY(place) : NSMaxY(place) - NSHeight(clip.bounds))];
    [pages.enclosingScrollView reflectScrolledClipView:clip];
}
@end
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static void Pump(double s) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static PDFAnnotation *Note(PDFPage *page, CGFloat y, NSString *text, NSString *author, double date) {
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, y, 20, 20) forType:PDFAnnotationSubtypeText withProperties:nil];
    a.contents = text; a.userName = author; a.color = NSColor.systemYellowColor;
    a.modificationDate = [NSDate dateWithTimeIntervalSinceReferenceDate:date];
    [page addAnnotation:a];
    return a;
}
static PDFDocument *Make(void) {
    PDFDocument *d = [PDFDocument new];
    NSImage *image = [NSImage imageWithSize:NSMakeSize(600, 800) flipped:NO drawingHandler:^BOOL(NSRect r) { [NSColor.whiteColor set]; NSRectFill(r); return YES; }];
    for (int i = 0; i < 4; i++) [d insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    return d;
}
static NSString *Titles(TSAnnotationListViewController *l) { return [[l.rows valueForKey:@"title"] componentsJoinedByString:@"|"]; }
static BOOL Seen(PDFView *v, PDFAnnotation *a) { return [v.visiblePages containsObject:a.page] && NSContainsRect(v.bounds, [v convertRect:a.bounds fromPage:a.page]); }

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    MyPDFKitView *first = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 450, 600, 450)], *second = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 600, 450)];
    TSDocument *owner = [TSDocument new];
    first.myDocument = owner; second.myDocument = owner; owner.active = first;
    [window.contentView addSubview:first]; [window.contentView addSubview:second];
    PDFDocument *pdf = Make();
    first.document = pdf; second.document = pdf;
    first.autoScales = NO; second.autoScales = NO; first.scaleFactor = 1; second.scaleFactor = 1;
    [first goToPage:[pdf pageAtIndex:0]]; [second goToPage:[pdf pageAtIndex:0]];

    // The content view of the drawer, as the nib has it.
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 216, 560)];
    NSView *outline = [[NSView alloc] initWithFrame:content.bounds];
    outline.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [content addSubview:outline];
    NSWindow *side = [[NSWindow alloc] initWithContentRect:content.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    side.releasedWhenClosed = NO;
    NSDrawer *drawer = [[NSDrawer alloc] initWithContentSize:content.frame.size preferredEdge:NSRectEdgeMaxX];
    drawer.contentView = content;
    // As in the nib, both parts know the drawer, and the first one also its search field.
    first->_drawer = drawer; second->_drawer = drawer;
    first->_searchField = [NSSearchField new];
    [first setupAnnotationList]; [first setupAnnotationList]; [second setupAnnotationList];
    TSPreviewDrawerPanes *panes = first.drawerPanes;
    Check(panes != nil && second.drawerPanes == nil && content.subviews.count == 3, @"one list, in the drawer of the first part");
    if (!panes) return 1;
    TSAnnotationListViewController *list = panes.list;
    Check(!panes.showsAnnotations && !outline.hidden && list.view.hidden, @"the outline is shown first");
    Check(NSMaxY(outline.frame) <= NSMinY(panes.control.frame), @"the outline is below the control");

    PDFAnnotation *a = Note([pdf pageAtIndex:0], 700, @"First remark", @"Uwe", 3000);
    PDFAnnotation *b = Note([pdf pageAtIndex:2], 200, @"Is Theorem 4 needed here? The bound also follows from the estimate in the section before, which does not need it.", @"Student", 9000);
    Note([pdf pageAtIndex:1], 400, @"Third", @"Uwe", 6000);
    TSAnnotationNoteFullSave(pdf, 0);
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check(list.rows.count == 0, @"nothing is read while the outline is shown");
    panes.control.selectedSegment = 1; [panes.control sendAction:panes.control.action to:panes.control.target];
    Check(outline.hidden && !list.view.hidden && list.shown, @"the annotations take the place of the outline");
    [content layoutSubtreeIfNeeded];
    Check([Titles(list) hasPrefix:@"First remark|Third|Is Theorem"], [@"page order: " stringByAppendingString:Titles(list)]);
    list.order = TSAnnotationOrderNewest;
    Check([Titles(list) hasPrefix:@"Is Theorem"] && [Titles(list) hasSuffix:@"First remark"], [@"newest first: " stringByAppendingString:Titles(list)]);
    list.search = @"uwe";
    Check([Titles(list) isEqualToString:@"Third|First remark"], [@"search: " stringByAppendingString:Titles(list)]);
    // Typed, and chosen in the menu, as by the user.
    list.search = @""; list.order = TSAnnotationOrderPage;
    [side.contentView addSubview:content];
    NSSearchField *field = nil; NSPopUpButton *order = nil;
    for (NSView *v in list.view.subviews) { if ([v isKindOfClass:NSSearchField.class]) field = (id)v; if ([v isKindOfClass:NSPopUpButton.class]) order = (id)v; }
    [side makeFirstResponder:field];
    [(NSTextView *)field.currentEditor insertText:@"stud" replacementRange:NSMakeRange(NSNotFound, 0)]; Pump(0.8);
    Check(list.rows.count == 1 && [list.rows[0].author isEqualToString:@"Student"], [@"typing searches: " stringByAppendingString:Titles(list)]);
    [side makeFirstResponder:nil]; list.search = @"";
    [order.menu performActionForItemAtIndex:2];
    Check(list.order == TSAnnotationOrderAuthor && [list.rows.firstObject.author isEqualToString:@"Student"], @"the menu sorts by author");
    list.search = @"zzz";
    Check(list.rows.count == 0 && !list.emptyLabel.hidden && list.emptyLabel.stringValue.length, @"nothing found is told");
    list.search = @""; list.order = TSAnnotationOrderPage;
    Check(list.emptyLabel.hidden, @"with rows nothing more is told");

    // Choosing rows.
    NSUInteger state = TSAnnotationContent(pdf);
    NSDate *date = b.modificationDate;
    NSArray<PDFAnnotation *> *onPage = [pdf pageAtIndex:2].annotations;
    first.moves = 0;
    [list.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO]; Pump(0.05);
    Check(first.moves == 0 && Seen(first, a), @"an annotation in view does not move the page");
    [list.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO]; Pump(0.05);
    Check(first.moves == 1 && Seen(first, b), @"the annotation comes into view");
    Check(second.moves == 0, @"the other part stays");
    Check(first.canGoBack && [pdf indexForPage:first.currentPage] == 2, @"PDFKit knows the page, and Back returns");
    Check(TSAnnotationContent(pdf) == state && [b.modificationDate isEqual:date] && first.currentSelection == nil && [[pdf pageAtIndex:2].annotations isEqual:onPage], @"the PDF is as it was");
    // A change keeps the row and the place.
    [first goToPage:[pdf pageAtIndex:0]]; first.moves = 0;
    Note([pdf pageAtIndex:0], 750, @"New", @"Uwe", 9999);
    TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check(list.rows.count == 4 && list.tableView.selectedRow == 3, @"the selected annotation stays selected in its new row");
    Check(first.moves == 0, @"a change does not move the Preview");
    // The part in use.
    owner.active = second;
    list.showAnnotation(b); Pump(0.05);
    Check(second.moves == 1 && first.moves == 0 && Seen(second, b), @"the part in use goes to the annotation");
    owner.active = first;
    // Closed, then open again.
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];
    Note([pdf pageAtIndex:3], 750, @"While closed", @"Uwe", 9999); TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check(list.rows.count == 4, @"a closed drawer reads nothing");
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    Check(list.rows.count == 5, @"open again, the list is up to date");
    if (argc > 1) {
        PDFAnnotation *mark = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, 300, 200, 14) forType:PDFAnnotationSubtypeHighlight withProperties:nil];
        mark.color = NSColor.systemOrangeColor; mark.userName = @"寺田"; [[pdf pageAtIndex:1] addAnnotation:mark];
        [list reloadNow];
        [content removeFromSuperview]; side.contentView = content;
        for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            side.appearance = [NSAppearance appearanceNamed:name];
            [content layoutSubtreeIfNeeded]; Pump(0.2); [content layoutSubtreeIfNeeded];
            NSBitmapImageRep *rep = [content bitmapImageRepForCachingDisplayInRect:content.bounds];
            [side.appearance performAsCurrentDrawingAppearance:^{
                NSGraphicsContext *c = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
                [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext = c;
                [NSColor.windowBackgroundColor set]; NSRectFill(content.bounds);
                [NSGraphicsContext restoreGraphicsState];
            }];
            [content cacheDisplayInRect:content.bounds toBitmapImageRep:rep];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithFormat:@"%s/annotation-list-%@.png", argv[1], name] atomically:YES];
        }
    }
    // Another PDF.
    first.document = Make(); Pump(0.05);
    Check(list.rows.count == 0, @"the rows of the PDF before are gone");
    Pump(1.6);
    if (failures == 0) puts("PASS: the list of the annotations in the drawer");
} return failures ? 1 : 0; }
'''
with tempfile.TemporaryDirectory(prefix='texshop-annotation-list-view-') as directory:
    temp = Path(directory)
    (temp / 'home/Library/Preferences').mkdir(parents=True)
    for name, text in code.items():
        (temp / name).write_text(text, encoding='utf-8')
    for name in ('MyPDFKitView.h', 'TSDocument.h', 'TSFullSplitWindow.h'):
        (temp / name).write_text('#pragma once\n' + (STAND_IN if name == 'MyPDFKitView.h' else '#import "MyPDFKitView.h"\n'), encoding='utf-8')
    (temp / 'main.m').write_text(MAIN, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-Wall', '-Wno-deprecated-declarations', '-Wno-nonnull', '-fobjc-arc',
                    '-I', str(temp), '-I', str(root / 'Tests'), *include_args(root), str(temp / 'main.m'), *[str(temp / n) for n in names],
                    '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit', '-o', str(temp / 'test')], check=True)
    done = subprocess.run([str(temp / 'test'), *([args.png] if args.png else [])], timeout=120, capture_output=True, text=True,
                          env=dict(os.environ, HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home')))
print(done.stdout, end='')
if args.mutation:
    sys.exit(1 if require_failed_check(args.mutation, done) else 0)
if done.returncode:
    print(done.stderr, file=sys.stderr)
sys.exit(1 if done.returncode else 0)
