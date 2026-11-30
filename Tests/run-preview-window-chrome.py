#!/usr/bin/env python3
"""The preview's appearance applies to the pages, not to the window frame.

On macOS 26 and later the preview runs under the toolbar. Forcing the PDF scroll
view to the light appearance used to make AppKit draw the title bar and the
toolbar light as well. Scroll bars are part of that frame: they keep the system's
appearance and are not inverted. On macOS 27 an overlay scroller copies the clip
view and the document view, so those take no appearance. The pages and the area
around them are still drawn light. For a dark preview the pages are inverted as
they are drawn, and the PDF view carries that choice; no view PDFKit magnifies (the
clip, the document view, a page view) carries a filter, since a filter there blurs
the pages when zoomed in. TeXShop leaves PDFKit's own views and layers alone: the
gutter of a preview whose look is not the window's is one color in the clip view, a
view TeXShop puts over the pages gets the filters at once, and the page overlays of a
dark preview cover a new page until it is drawn and show the selection.

The windows are never ordered on screen. Defaults stay in memory.
"""
import argparse, os, subprocess, tempfile
from pathlib import Path
from production_fragments import method, verify_embedded
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['scroll-appearance', 'document-filters', 'page-state', 'overlay-filters', 'gutter', 'page-provider', 'cover-missing', 'cover-stays', 'selection-missing', 'selection-multiplied', 'overlay-in-pdf'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
header = (root / 'Sources/Preview/TSPreviewAppearance.h').read_text()
overlay_source = (root / 'Sources/Preview/TSPreviewPageOverlay.m').read_text()
view_source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
view_methods = [method(view_source, signature) for signature in (
    '- (void)setScaleFactor:(CGFloat)scale', '- (void)setFrameSize:(NSSize)newSize',
    '- (void)setDisplayMode:(PDFDisplayMode)mode',
    '- (void)keepHorizontalPositionDuring:(void (NS_NOESCAPE ^)(void))navigation',
    '- (BOOL)scrollingKeepsPage', '- (BOOL)isPageTurnFromScrolling:(SEL)selector',
    '- (void)revealCurrentPageBelowToolbar', '- (void)goToNextPage:(id)sender',
    '- (NSMenu *)menuForEvent:(NSEvent *)theEvent',
    '- (MyPDFKitView *)previewPartForMenuEvent: (NSEvent *)theEvent',
    '- (PDFDestination *)internalLinkDestinationAtPoint: (NSPoint)viewPoint',
    '- (IBAction) takeDestinationFromOutline: (id) sender',
    '- (void) rotateClockwise:sender',
    '- (void) rotateCounterclockwise:sender',
    '- (void) goBack:sender',
    '- (void) goForward: sender',
    '- (void)tsPreviewSelectionChanged:(NSNotification *)note')]
fragments = [('complete method: ' + item.split('\n', 1)[0], view_source, item) for item in view_methods]
# The document preview and the Experiment preview call the hook right after PDFKit's -setDocument:.
set_document = method(view_source, '- (void)setDocument:(PDFDocument *)document')
assert '    TSPreviewSetDocument(self, ^{ [super setDocument:document]; });\n' in set_document, 'MyPDFKitView -setDocument: goes through TSPreviewSetDocument'
scrap_source = (root / 'Sources/Preview/ScrapPDFKitView.m').read_text(encoding='latin1')
assert '    TSPreviewSetDocument(self, ^{ [super setDocument:document]; });\n' in method(scrap_source, '- (void)setDocument:(PDFDocument *)document'), 'ScrapPDFKitView -setDocument: goes through TSPreviewSetDocument'
if args.mutation == 'scroll-appearance':
    old = '    scrollView.appearance = nil;\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '    scrollView.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];\n', 1)
elif args.mutation == 'document-filters':
    # The 6.00 beta 4 filters on the document view: views there are magnified, and the pages blur.
    old = '    documentView.contentFilters = @[];\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '    documentView.contentFilters = TSPreviewInversionFilters();\n', 1)
elif args.mutation == 'page-state':
    # The PDF view is not told to draw its pages inverted.
    old = '        objc_setAssociatedObject(preview, TSPreviewPagesInvertedKey, @(invert), OBJC_ASSOCIATION_RETAIN);\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '', 1)
elif args.mutation == 'overlay-filters':
    # A view over the pages, such as a link popup, is no longer inverted.
    old = '    NSArray *wanted = invert ? TSPreviewInversionFilters() : @[];\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '    NSArray *wanted = @[];\n', 1)
elif args.mutation == 'gutter':
    # The gutter keeps PDFKit's color of the window's look around the pages.
    old = '    TSPreviewPlaceGutter(scrollView, invert);\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '', 1)
elif args.mutation == 'page-provider':
    # No page overlays: a new page flashes white, and a selection sinks into a dark page.
    old = '    if (!view.pageOverlayViewProvider) {\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '    if ((0)) {\n', 1)
elif args.mutation in ('cover-missing', 'cover-stays', 'selection-missing', 'selection-multiplied', 'overlay-in-pdf'):
    old, new = {
        'cover-missing': ('    overlay.covers = TSPreviewPagesInverted(view);\n', '    overlay.covers = NO;\n'),
        'cover-stays': ('            view.covers = NO;\n    });\n}\n', '            (void)view;\n    });\n}\n'),
        'selection-missing': ('    [self fillSelection:view.currentSelection color:[self selectionColor]];\n', ''),
        'selection-multiplied': ('[CIFilter filterWithName:@"CIScreenBlendMode"]', '[CIFilter filterWithName:@"CIMultiplyBlendMode"]'),
        'overlay-in-pdf': (' || !NSGraphicsContext.currentContext.drawingToScreen)', ')'),
    }[args.mutation]
    assert overlay_source.count(old) >= 1, args.mutation
    overlay_source = overlay_source.replace(old, new)
view_text = '\n'.join(view_methods)

program = r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TestAppKitIsolation.h"
#import "TSContentZoom.h"
#import "TSPreviewHorizontalPosition.h"
#import "TSPreviewScrollerKeeper.h"
#import "TSScrollPageTurn.h"
@interface NSObject (ChromeDocumentMessages)
- (void)updatePreviewLayoutControls;
- (NSMenu *)getContextMenu;
@end
#define SUD NSUserDefaults.standardUserDefaults
#define NoScrollPageTurnKey @"NoScrollPageTurn"
#define NEW_PDF_FIT_TO_NONE 2
#define NEW_PDF_FIT_TO_CONTENT_WIDTH 6
#define PDF_SINGLE_PAGE_STYLE 1
#define PDF_TWO_PAGE_STYLE 2
#define PDF_MULTI_PAGE_STYLE 3
#define PDF_DOUBLE_MULTI_PAGE_STYLE 4
HEADER
static int checks;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static NSString *Match(NSAppearance *appearance) {
    return [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
}
static NSView *FindClass(NSView *view, NSString *name) {
    if ([NSStringFromClass(view.class) isEqualToString:name]) return view;
    for (NSView *subview in view.subviews) {
        NSView *found = FindClass(subview, name);
        if (found) return found;
    }
    return nil;
}
static void Pump(void) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
}
static PDFDocument *Document(void) {
    PDFDocument *document = [PDFDocument new];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(300, 400)];
    [image lockFocus];
    [[NSColor whiteColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 300, 400));
    [image unlockFocus];
    [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
    return document;
}
static void CheckScrollersFollowSystem(NSScrollView *scroll, NSString *systemName, NSString *what) {
    BOOL found = NO;
    for (NSView *subview in scroll.subviews) {
        if (![subview isKindOfClass:NSScroller.class]) continue;
        found = YES;
        check(subview.appearance == nil, [what stringByAppendingString:@": the scroller has no explicit appearance"]);
        check(subview.contentFilters.count == 0, [what stringByAppendingString:@": the scroller is not inverted"]);
        check([Match(subview.effectiveAppearance) isEqual:systemName], [what stringByAppendingString:@": the scroller follows the system"]);
    }
    check(found, [what stringByAppendingString:@": a scroller is present"]);
}
// The gutter of a preview whose look is not the window's (TSPreviewPlaceGutter): one color in the
// clip view, under the document view; -1 when there is none.
static CGFloat GutterGray(NSScrollView *scroll) {
    NSView *gutter = objc_getAssociatedObject(scroll, sel_getUid("tsPreviewGutter"));
    if (!gutter || gutter.hidden || gutter.superview != scroll.contentView || scroll.contentView.subviews.firstObject != gutter ||
        !NSContainsRect(gutter.frame, scroll.contentView.bounds) || !gutter.layer.backgroundColor) return -1;
    NSColor *color = [[NSColor colorWithCGColor:gutter.layer.backgroundColor] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return (color.redComponent + color.greenComponent + color.blueComponent) / 3;
}
// PDFKit's page views, and the layers in them, keep what PDFKit gave them.
static BOOL PageLayersUntouched(CALayer *layer, int depth) {
    for (CALayer *sublayer in layer.sublayers) {
        if (sublayer.filters.count) return NO;
        if (depth < 5 && !PageLayersUntouched(sublayer, depth + 1)) return NO;
    }
    return YES;
}
static void CheckPageViews(NSScrollView *scroll, NSString *systemName, BOOL inverted, NSString *what) {
    check(scroll.contentView.appearance == nil && scroll.contentView.contentFilters.count == 0,
          [what stringByAppendingString:@": the clip stays with the system"]);
    check([Match(scroll.contentView.effectiveAppearance) isEqual:systemName],
          [what stringByAppendingString:@": the clip follows the system"]);
    check(scroll.documentView.appearance == nil,
          [what stringByAppendingString:@": the document view takes no appearance"]);
    check(scroll.documentView.contentFilters.count == 0,
          [what stringByAppendingString:@": the document view, magnified by PDFKit, carries no filters"]);
    NSView *pdfView = scroll.superview;
    while (pdfView && ![pdfView isKindOfClass:PDFView.class]) pdfView = pdfView.superview;
    check(pdfView && TSPreviewPagesInverted(pdfView) == inverted,
          [what stringByAppendingString:@": the PDF view draws its pages inverted for a dark preview only"]);
    BOOL page = NO;
    for (NSView *child in scroll.documentView.subviews) {
        if (![NSStringFromClass(child.class) containsString:@"Page"]) continue;
        page = YES;
        check(child.appearance == nil && child.contentFilters.count == 0,
              [what stringByAppendingString:@": PDFKit's page view keeps its own appearance and carries no filters"]);
        check(PageLayersUntouched(child.layer, 0), [what stringByAppendingString:@": the layers in a page view carry no filters"]);
    }
    check(page, [what stringByAppendingString:@": a page view is present"]);
    CGFloat gray = GutterGray(scroll);
    BOOL darkWindow = [Match(scroll.effectiveAppearance) isEqual:NSAppearanceNameDarkAqua];
    if (inverted)
        check(gray >= 0 && gray < 0.35, [what stringByAppendingString:@": the gutter around dark pages is the inverted light gutter"]);
    else if (darkWindow)
        check(gray > 0.8, [what stringByAppendingString:@": the gutter around light pages in a dark window is light"]);
    else
        check(gray < 0, [what stringByAppendingString:@": light pages in a light window keep PDFKit's gutter"]);
}
static void CheckChrome(NSWindow *window, PDFView *pdf, NSString *systemName, BOOL inverted) {
    Pump();
    [window layoutIfNeeded];
    [pdf layoutSubtreeIfNeeded];
    NSView *titlebar = FindClass(window.contentView.superview, @"NSTitlebarView");
    check(titlebar != nil, @"the window has a title bar");
    check([Match(window.effectiveAppearance) isEqual:systemName], @"the window follows the system");
    check([Match(titlebar.effectiveAppearance) isEqual:systemName], @"the title bar follows the system, not the preview");
    NSScrollView *scroll = pdf.documentView.enclosingScrollView;
    check(scroll.appearance == nil && scroll.contentFilters.count == 0, @"the scroll view keeps the system's appearance and does not invert the pocket");
    CheckPageViews(scroll, systemName, inverted, @"the preview");
    CheckScrollersFollowSystem(scroll, systemName, @"the preview");
    // The views of the scroll view, the blur under the toolbar among them, keep the window's
    // look, and so does its background, which that blur takes.
    for (NSView *subview in scroll.subviews)
        check(subview.appearance == nil && subview.contentFilters.count == 0, @"the views of the scroll view are left alone");
    check(scroll.drawsBackground, @"the scroll view keeps its background under the toolbar");
}
@interface TSPreviewWindow : NSObject
@property (nonatomic, weak) PDFView *pdf;
@property (nonatomic, weak) PDFView *myPDFKitView;
@end
@interface MyPDFKitView : PDFView {
    BOOL _fittingContentWidth;
    NSInteger resizeOption;
    NSInteger pageStyle;
    NSPoint menuPoint;
}
@property (nonatomic, strong) id myDocument;
@property (nonatomic, strong) TSPreviewWindow *myPDFWindow;
- (void)fitContentWidthKeepingTop:(TSContentTop)top;
- (void)cleanupMarquee:(BOOL)terminate;
- (BOOL)beginKeepingPinnedLinkPreviewOnPage;
- (void)endKeepingPinnedLinkPreviewOnPage:(BOOL)began;
- (void)closeOtherViewPinnedLinkPreview;
@end
@implementation MyPDFKitView
// The other view of Switch Views has its own test, run-preview-switch-views.py.
- (void)closeOtherViewPinnedLinkPreview {}
- (void)fitContentWidthKeepingTop:(TSContentTop)top {}
- (void)closePinnedLinkPreview {}
- (void)keepPinnedLinkPreviewThroughMove {}
- (void)cleanupMarquee:(BOOL)terminate {}
- (void)cleanupMarqueeKeepingPinnedLinkPreview {}
- (BOOL)beginKeepingPinnedLinkPreviewOnPage { return NO; }
- (void)endKeepingPinnedLinkPreviewOnPage:(BOOL)began {}
// Turning the pages has its own test, run-preview-switch-views.py; here they only turn.
- (void)rotatePagesClockwise:(BOOL)clockwise onlyCurrent:(BOOL)onlyCurrent {
    if (!self.document.pageCount) return;
    NSInteger delta = clockwise ? 90 : -90;
    for (NSUInteger i = 0; i < self.document.pageCount; i++) {
        PDFPage *page = [self.document pageAtIndex:i];
        page.rotation = (page.rotation + delta + 360) % 360;
    }
    [self layoutDocumentView];
    [self layoutSubtreeIfNeeded];
}
// The production -setDocument: does more; the part this test needs is checked in its source above.
- (void)setDocument:(PDFDocument *)document { TSPreviewSetDocument(self, ^{ [super setDocument:document]; }); }
VIEWMETHODS
@end
@implementation TSPreviewWindow
@end
@interface OutlineSource : NSObject <NSOutlineViewDataSource>
@property (nonatomic, strong) PDFOutline *item;
@end
@implementation OutlineSource
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item { return item ? 0 : 1; }
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item { return self.item; }
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item { return NO; }
@end
static void CheckLateBar(PDFView *pdf, BOOL inverted, NSString *what) {
    [pdf layoutSubtreeIfNeeded];
    NSScrollView *scroll = pdf.documentView.enclosingScrollView;
    NSScroller *bar = scroll.horizontalScroller;
    check(scroll.hasHorizontalScroller && bar != nil, [what stringByAppendingString:@": the horizontal scroller is present"]);
    check(bar.appearance == nil && bar.contentFilters.count == 0, [what stringByAppendingString:@": the new scroller is window chrome"]);
    check([Match(bar.effectiveAppearance) isEqual:NSAppearanceNameDarkAqua], [what stringByAppendingString:@": the new scroller follows the dark system"]);
    check(scroll.appearance == nil && scroll.contentFilters.count == 0, [what stringByAppendingString:@": the scroll view stays with the system"]);
    CheckPageViews(scroll, NSAppearanceNameDarkAqua, inverted, what);
    for (NSView *subview in scroll.subviews)
        check(subview.appearance == nil && subview.contentFilters.count == 0, [what stringByAppendingString:@": the views of the scroll view stay untouched"]);
    NSView *titlebar = FindClass(pdf.window.contentView.superview, @"NSTitlebarView");
    check([Match(titlebar.effectiveAppearance) isEqual:NSAppearanceNameDarkAqua], [what stringByAppendingString:@": the title bar stays dark"]);
}
static PDFDocument *TallPage(void) {
    PDFDocument *document = [PDFDocument new];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(410, 1100)];
    [image lockFocus];
    [[NSColor whiteColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 410, 1100));
    [image unlockFocus];
    [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:0];
    return document;
}
static PDFDocument *PagesOfWidths(CGFloat first, CGFloat second) {
    PDFDocument *document = [PDFDocument new];
    CGFloat widths[2] = {first, second};
    for (int i = 0; i < 2; i++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(widths[i], 380)];
        [image lockFocus];
        [[NSColor whiteColor] setFill];
        NSRectFill(NSMakeRect(0, 0, widths[i], 380));
        [image unlockFocus];
        [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    }
    return document;
}
static MyPDFKitView *SpreadPreview(PDFDocument *document, PDFDisplayMode mode) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 550)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSPreviewChromeSpread"];
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    MyPDFKitView *pdf = [[MyPDFKitView alloc] initWithFrame:window.contentView.bounds];
    pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    pdf.autoScales = NO;
    pdf.displayMode = mode;
    pdf.document = document;
    [window.contentView addSubview:pdf];
    [window layoutIfNeeded];
    [pdf layoutSubtreeIfNeeded];
    pdf.scaleFactor = 1;
    [pdf goToFirstPage:nil];
    return pdf;
}
static PDFDestination *WideDestination(PDFView *pdf) {
    return [[PDFDestination alloc] initWithPage:[pdf.document pageAtIndex:1] atPoint:NSMakePoint(30, 45)];
}
static void ChooseOutline(MyPDFKitView *pdf) {
    PDFOutline *root = [PDFOutline new];
    PDFOutline *child = [PDFOutline new];
    child.label = @"wide";
    child.destination = WideDestination(pdf);
    [root insertChild:child atIndex:0];
    pdf.document.outlineRoot = root;
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"outline"];
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    OutlineSource *source = [OutlineSource new];
    source.item = child;
    outline.dataSource = source;
    [outline reloadData];
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    check([outline itemAtRow:outline.selectedRow] == child, @"the outline row is the wider page");
    [pdf takeDestinationFromOutline:outline];
}
static void FollowLink(PDFView *pdf) {
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(10, 10, 60, 20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.action = [[PDFActionGoTo alloc] initWithDestination:WideDestination(pdf)];
    [[pdf.document pageAtIndex:0] addAnnotation:link];
    [pdf performAction:link.action];
}
static PDFDocument *TextPages(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef sink = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect media = CGRectMake(0, 0, 410, 380);
    CGContextRef pdf = CGPDFContextCreate(sink, &media, NULL);
    CGFloat widths[2] = {410, 1100};
    for (int i = 0; i < 2; i++) {
        CGRect box = CGRectMake(0, 0, widths[i], 380);
        NSDictionary *info = @{(__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&box length:sizeof(box)]};
        CGPDFContextBeginPage(pdf, (__bridge CFDictionaryRef)info);
        CGContextSelectFont(pdf, "Helvetica", 18, kCGEncodingMacRoman);
        CGContextSetRGBFillColor(pdf, 0, 0, 0, 1);
        CGContextShowTextAtPoint(pdf, 40, 40, "Wide page", 9);
        CGPDFContextEndPage(pdf);
    }
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    CGDataConsumerRelease(sink);
    return [[PDFDocument alloc] initWithData:data];
}
static void ChooseTwoPages(PDFView *pdf) {
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(200, 240)
        modifierFlags:0 timestamp:0 windowNumber:pdf.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    NSMenu *menu = [pdf menuForEvent:event];
    NSMenuItem *item = nil;
    for (NSMenuItem *candidate in menu.itemArray)
        if ([candidate.title isEqualToString:@"Two Pages"]) item = candidate;
    check(item != nil && item.action == NSSelectorFromString(@"_setDoublePage:"), @"the context menu offers Two Pages");
    [NSApp sendAction:item.action to:item.target ?: pdf from:item];
}
static MyPDFKitView *LatePreview(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 750, 550)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSPreviewChromeLate"];
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    MyPDFKitView *pdf = [[MyPDFKitView alloc] initWithFrame:window.contentView.bounds];
    pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    pdf.autoScales = NO;
    pdf.displayMode = kPDFDisplaySinglePage;
    pdf.document = Document();
    [window.contentView addSubview:pdf];
    [window layoutIfNeeded];
    [pdf layoutSubtreeIfNeeded];
    return pdf;
}
static PDFDocument *ManyPages(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef sink = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 410, 380);
    CGContextRef pdf = CGPDFContextCreate(sink, &box, NULL);
    for (int i = 0; i < 12; i++) {
        CGPDFContextBeginPage(pdf, NULL);
        CGContextSetRGBFillColor(pdf, 0, 0, 0, 1);
        CGContextFillRect(pdf, CGRectMake(12, 14, 9, 9));
        CGPDFContextEndPage(pdf);
    }
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    CGDataConsumerRelease(sink);
    return [[PDFDocument alloc] initWithData:data];
}
static void Settle(void) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.55]];
}
static NSSet *PagePointers(PDFView *pdf) {
    NSMutableSet *set = [NSMutableSet set];
    for (NSView *child in pdf.documentView.subviews)
        if ([NSStringFromClass(child.class) containsString:@"Page"])
            [set addObject:[NSValue valueWithPointer:(__bridge void *)child]];
    return set;
}
static NSView *FrontPage(PDFView *pdf) {
    NSView *found = nil;
    CGFloat best = 0;
    for (NSView *child in pdf.documentView.subviews) {
        if (![NSStringFromClass(child.class) containsString:@"Page"]) continue;
        NSRect coverage = NSIntersectionRect([pdf convertRect:child.bounds fromView:child], pdf.bounds);
        CGFloat area = coverage.size.width * coverage.size.height;
        if (area > best) { best = area; found = child; }
    }
    return found;
}
static void TurnWheel(PDFView *pdf) {
    NSView *hit = FrontPage(pdf);
    check(hit != nil, @"the wheel hits a page in the preview");
    for (int i = 0; i < 12; i++) {
        CGEventRef event = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 1, -10);
        NSEvent *wheel = [NSEvent eventWithCGEvent:event];
        [hit scrollWheel:wheel];
        CFRelease(event);
        hit = FrontPage(pdf) ?: hit;
    }
}
static void CheckWatchCloses(void) {
    @autoreleasepool {
        MyPDFKitView *view = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 220, 180)];
        PDFDocument *document = [PDFDocument new];
        [document insertPage:[[PDFPage alloc] init] atIndex:0];
        view.document = document;
        NSScrollView *scroll = view.documentView.enclosingScrollView;
        check(scroll != nil, @"a preview has a scroll view");
        check([view.pageOverlayViewProvider isKindOfClass:NSClassFromString(@"TSPreviewPageOverlayProvider")],
              @"a preview gives PDFKit its page overlays before the document is laid out");
        TSApplyPreviewInversion(scroll, NO);
        NSView *added = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        TSPreviewAddOverlay(view, added);
        check(added.superview == view.documentView && added.appearance == [NSAppearance appearanceNamed:NSAppearanceNameAqua] &&
              added.contentFilters.count == 0, @"a view put over the pages of a light preview is added and made light");
        NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [view.documentView addSubview:plain];
        check(plain.appearance == nil, @"a view PDFKit adds is left alone");
        [plain removeFromSuperview];
        TSApplyPreviewInversion(scroll, YES);
        check(added.contentFilters.count == 3, @"a view over the pages takes the filters when the preview turns dark");
        [added removeFromSuperview];
        NSView *first = view.documentView;
        PDFDocument *next = [PDFDocument new];
        [next insertPage:[[PDFPage alloc] init] atIndex:0];
        view.document = next;
        check(view.documentView != first, @"a new document comes with a new document view");
        check(view.documentView.contentFilters.count == 0, @"the new document view carries no filters");
        check(TSPreviewPagesInverted(view), @"the PDF view still draws its pages inverted after a new document");
        NSView *late = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        TSPreviewAddOverlay(view, late);
        check(late.appearance == [NSAppearance appearanceNamed:NSAppearanceNameAqua] && late.contentFilters.count == 3,
              @"a view put over the pages of the new document view is light and inverted at once");
        [late removeFromSuperview];
        TSApplyPreviewInversion(view.documentView.enclosingScrollView, NO);
        check(!TSPreviewPagesInverted(view), @"a light preview draws its pages as they are");
    }
    @autoreleasepool {
        // A window that does not use Auto Layout tells where its content lies right after the
        // first document of a preview with page overlays.
        NSWindow *plainWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        plainWindow.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSPreviewChromeLayoutTest"];
        MyPDFKitView *view = [[MyPDFKitView alloc] initWithFrame:plainWindow.contentView.bounds];
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [plainWindow.contentView addSubview:view];
        PDFDocument *document = [PDFDocument new];
        [document insertPage:[[PDFPage alloc] init] atIndex:0];
        view.document = document;
        NSRect content = plainWindow.contentLayoutRect;
        check(view.pageOverlayViewProvider != nil && NSMinY(content) >= 0 && NSMaxY(content) <= NSHeight(plainWindow.frame) + 0.5 &&
              NSHeight(content) > 100, [NSString stringWithFormat:@"the window tells where its content lies right after the first document (%@)", NSStringFromRect(content)]);
    }
    NSHashTable *views = [NSHashTable weakObjectsHashTable];
    for (int i = 0; i < 24; i++) {
        @autoreleasepool {
            PDFView *view = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 220, 180)];
            PDFDocument *document = [PDFDocument new];
            [document insertPage:[[PDFPage alloc] init] atIndex:0];
            view.document = document;
            NSScrollView *scroll = view.documentView.enclosingScrollView;
            if (!scroll) { check(NO, @"a closing preview has a scroll view"); return; }
            TSApplyPreviewInversion(scroll, NO);
            [views addObject:view];
        }
    }
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    check(views.allObjects.count == 0, @"closed previews are released");
}
// The page views PDFKit adds after a new document are drawn inverted, or not, from the moment
// they exist, however late they come, and keep their own appearance: the check runs every 10 ms
// for a second, not once at a set time.
static void CheckPagesLightAsTheyCome(PDFView *pdf, BOOL inverted, NSString *what) {
    BOOL sawPage = NO, untouched = YES, filtered = YES;
    for (int i = 0; i < 100; i++) {
        NSView *documentView = pdf.documentView;
        if (documentView.contentFilters.count || TSPreviewPagesInverted(pdf) != inverted) filtered = NO;
        for (NSView *child in documentView.subviews) {
            if (![NSStringFromClass(child.class) containsString:@"Page"]) continue;
            sawPage = YES;
            if (child.appearance || child.contentFilters.count) untouched = NO;
        }
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    check(sawPage, [what stringByAppendingString:@": page views come"]);
    check(filtered, [what stringByAppendingString:@": the PDF view draws inverted from the start, and the document view carries no filters"]);
    check(untouched, [what stringByAppendingString:@": PDFKit's page views keep their own appearance"]);
}
// The page overlay over a page (TSPreviewPageOverlay.m), as PDFKit shows it.
static NSView *OverlayOn(PDFView *pdf, PDFPage *page) {
    NSView *found = nil;
    for (NSView *child in pdf.documentView.subviews)
        for (NSView *overlay in child.subviews)
            if ([overlay isKindOfClass:NSClassFromString(@"TSPreviewPageOverlay")] && [overlay valueForKey:@"page"] == page) found = overlay;
    return found;
}
// The opaque share of what the overlay draws over a rectangle of the page, 0 to 1.
static CGFloat OverlayCover(PDFView *pdf, PDFPage *page, NSRect onPage) {
    NSView *overlay = OverlayOn(pdf, page);
    if (!overlay) return -1;
    NSRect rect = NSIntersectionRect([overlay convertRect:[pdf convertRect:onPage fromPage:page] fromView:pdf], overlay.bounds);
    if (NSIsEmptyRect(rect)) return -1;
    NSBitmapImageRep *rep = [overlay bitmapImageRepForCachingDisplayInRect:overlay.bounds];
    [overlay cacheDisplayInRect:overlay.bounds toBitmapImageRep:rep];
    NSUInteger hit = 0, all = 0;
    CGFloat sx = rep.pixelsWide / NSWidth(overlay.bounds), sy = rep.pixelsHigh / NSHeight(overlay.bounds);
    for (CGFloat x = NSMinX(rect) + 1; x < NSMaxX(rect) - 1; x += 2)
        for (CGFloat y = NSMinY(rect) + 1; y < NSMaxY(rect) - 1; y += 2) {
            NSInteger px = (NSInteger)(x * sx), py = (NSInteger)((overlay.isFlipped ? y : NSHeight(overlay.bounds) - y) * sy);
            if (px < 0 || py < 0 || px >= rep.pixelsWide || py >= rep.pixelsHigh) continue;
            all++;
            if ([rep colorAtX:px y:py].alphaComponent > 0.9) hit++;
        }
    return all ? (CGFloat)hit / all : -1;
}
static PDFDocument *TextPage(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef sink = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 410, 380);
    CGContextRef pdf = CGPDFContextCreate(sink, &box, NULL);
    CGPDFContextBeginPage(pdf, NULL);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:pdf flipped:NO];
    for (int line = 0; line < 8; line++)
        [@"Selected text on a dark page stays visible." drawAtPoint:NSMakePoint(20, 330 - 30 * line)
            withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14]}];
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextEndPage(pdf);
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    CGDataConsumerRelease(sink);
    return [[PDFDocument alloc] initWithData:data];
}
// The page overlays of a dark preview: a page PDFKit has just added is covered with the inverted
// paper until PDFKit has drawn it, and the selection is screened over the page. A light preview
// draws nothing over its pages.
static void CheckPageOverlays(MyPDFKitView *pdf) {
    pdf.document = TextPage();
    TSApplyPreviewInversion(pdf.documentView.enclosingScrollView, YES);
    pdf.scaleFactor = 1.25;
    Settle();
    PDFPage *page = [pdf.document pageAtIndex:0];
    NSView *overlay = OverlayOn(pdf, page);
    check(overlay != nil && [overlay hitTest:[overlay convertPoint:NSMakePoint(NSMidX(overlay.bounds), NSMidY(overlay.bounds)) toView:overlay.superview]] == nil,
          @"a dark page has its overlay, which lets clicks through to the page");
    // A new page view, as PDFKit adds it while scrolling: covered until PDFKit draws the page.
    pdf.document = TextPage();
    page = [pdf.document pageAtIndex:0];
    pdf.scaleFactor = 1.3;
    [pdf layoutSubtreeIfNeeded];
    overlay = OverlayOn(pdf, page);
    check(overlay && [[overlay valueForKey:@"covers"] boolValue] && OverlayCover(pdf, page, NSMakeRect(20, 20, 300, 300)) > 0.9,
          @"a page PDFKit has just added to a dark preview is covered with the inverted paper");
    TSPreviewPageDrawn(pdf, page);
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    check(overlay && ![[overlay valueForKey:@"covers"] boolValue], @"the page is uncovered once PDFKit has drawn it");
    PDFSelection *first = [page selectionForRect:NSMakeRect(10, 250, 300, 90)];
    check(first.string.length > 0, @"the text page has text to select");
    [pdf setCurrentSelection:first animate:NO];
    Settle();
    NSRect line = [first.selectionsByLine.firstObject boundsForPage:page];
    check(OverlayCover(pdf, page, line) > 0.9, @"the selection is drawn over a dark page");
    check(OverlayCover(pdf, page, NSMakeRect(10, 20, 300, 60)) < 0.05, @"the overlay draws nothing away from the selection");
    {
        // A PDF made of the view, as for the magnifying glass, keeps the pages as PDFKit draws them.
        NSView *over = OverlayOn(pdf, page);
        NSData *data = [over dataWithPDFInsideRect:over.bounds];
        PDFDocument *made = [[PDFDocument alloc] initWithData:data];
        NSImage *picture = [made.pageCount ? [made pageAtIndex:0] : nil thumbnailOfSize:NSMakeSize(200, 200) forBox:kPDFDisplayBoxMediaBox];
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithData:picture.TIFFRepresentation];
        NSUInteger dark = 0;
        for (NSInteger x = 0; x < rep.pixelsWide; x += 3)
            for (NSInteger y = 0; y < rep.pixelsHigh; y += 3)
                if ([[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].brightnessComponent < 0.9) dark++;
        check(rep != nil && dark == 0, [NSString stringWithFormat:@"a PDF made of the overlay has nothing drawn in it (%lu)", (unsigned long)dark]);
    }
    check([[overlay.layer.compositingFilter valueForKey:@"name"] isEqual:@"CIScreenBlendMode"],
          @"the selection is screened over the page, as a selection on a light page looks once inverted");
    pdf.scaleFactor = 3.18; Settle(); pdf.scaleFactor = 1.25; Settle();
    overlay = OverlayOn(pdf, page);
    check(pdf.currentSelection.string.length > 0 && OverlayCover(pdf, page, line) > 0.9,
          @"a kept selection is still shown when the page is zoomed in and out");
    // Highlights of found text, set without a change of the selection.
    [pdf setCurrentSelection:nil];
    Settle();
    check(OverlayCover(pdf, page, line) < 0.05, @"a selection taken away is no longer shown");
    PDFSelection *found = [[pdf.document findString:@"visible" withOptions:0] firstObject];
    check(found != nil, @"the text page has a word to highlight");
    found.color = NSColor.yellowColor;
    pdf.highlightedSelections = @[found];
    TSPreviewShowSelections(pdf);
    Settle();
    check(OverlayCover(pdf, page, [found boundsForPage:page]) > 0.5, @"highlights of found text on a dark page are shown as well");
    pdf.highlightedSelections = nil;
    [pdf setCurrentSelection:[page selectionForRect:NSMakeRect(10, 100, 300, 90)] animate:NO];
    Settle();
    TSApplyPreviewInversion(pdf.documentView.enclosingScrollView, NO);
    Settle();
    check(OverlayCover(pdf, page, NSMakeRect(10, 100, 300, 90)) < 0.05, @"a light preview draws nothing over its pages");
    // A light preview does not cover a new page.
    pdf.document = TextPage();
    pdf.scaleFactor = 1.35;
    [pdf layoutSubtreeIfNeeded];
    overlay = OverlayOn(pdf, [pdf.document pageAtIndex:0]);
    check(overlay && ![[overlay valueForKey:@"covers"] boolValue], @"a light preview does not cover a new page");
    [pdf setCurrentSelection:nil];
}
static void CheckReadingPages(PDFView *pdf, BOOL inverted, NSString *what, NSTimeInterval wait) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:wait]];
    [pdf layoutSubtreeIfNeeded];
    NSScrollView *scroll = pdf.documentView.enclosingScrollView;
    CheckPageViews(scroll, NSAppearanceNameDarkAqua, inverted, what);
    CheckScrollersFollowSystem(scroll, NSAppearanceNameDarkAqua, what);
    BOOL shown = NO;
    for (NSView *child in scroll.documentView.subviews) {
        if (![NSStringFromClass(child.class) containsString:@"Page"]) continue;
        NSRect coverage = NSIntersectionRect([pdf convertRect:child.bounds fromView:child], pdf.bounds);
        if (coverage.size.width * coverage.size.height > 1000) shown = YES;
    }
    check(shown, [what stringByAppendingString:@": a page is on screen"]);
}
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 520)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
            backing:NSBackingStoreBuffered defer:NO];
        window.toolbarStyle = NSWindowToolbarStyleExpanded;
        window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSPreviewChromeTest"];
        window.styleMask |= NSWindowStyleMaskFullSizeContentView;
        PDFView *pdf = [[PDFView alloc] initWithFrame:window.contentView.bounds];
        pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        pdf.autoScales = YES;
        pdf.document = Document();
        [window.contentView addSubview:pdf];
        [window layoutIfNeeded];
        [pdf layoutSubtreeIfNeeded];
        // PDFKit creates the page view when the magnification changes, not at the first layout.
        if (pdf.documentView.subviews.count == 0) pdf.scaleFactor = 1.5;
        [pdf layoutSubtreeIfNeeded];
        NSScrollView *scroll = pdf.documentView.enclosingScrollView;

        TSApplyPreviewInversion(scroll, NO);
        CheckChrome(window, pdf, NSAppearanceNameDarkAqua, NO);
        NSBitmapImageRep *rep = [pdf bitmapImageRepForCachingDisplayInRect:pdf.bounds];
        [pdf cacheDisplayInRect:pdf.bounds toBitmapImageRep:rep];
        NSColor *gutter = [[rep colorAtX:2 y:rep.pixelsHigh / 2] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        check(gutter.redComponent > 0.7, @"a light preview keeps a light area around the page in a dark window");

        TSApplyPreviewInversion(scroll, YES);
        CheckChrome(window, pdf, NSAppearanceNameDarkAqua, YES);

        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        TSApplyPreviewInversion(scroll, YES);
        CheckChrome(window, pdf, NSAppearanceNameAqua, YES);
        TSApplyPreviewInversion(scroll, NO);
        CheckChrome(window, pdf, NSAppearanceNameAqua, NO);

        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        MyPDFKitView *magnified = LatePreview();
        TSApplyPreviewInversion(magnified.documentView.enclosingScrollView, YES);
        check(!magnified.documentView.enclosingScrollView.hasHorizontalScroller, @"magnifying starts without a horizontal scroller");
        magnified.scaleFactor = 4;
        CheckLateBar(magnified, YES, @"magnifying the document preview");
        MyPDFKitView *narrowed = LatePreview();
        narrowed.scaleFactor = 0.5;
        TSApplyPreviewInversion(narrowed.documentView.enclosingScrollView, YES);
        narrowed.scaleFactor = 1;
        check(!narrowed.documentView.enclosingScrollView.hasHorizontalScroller, @"narrowing starts without a horizontal scroller");
        [narrowed setFrameSize:NSMakeSize(120, 550)];
        CheckLateBar(narrowed, YES, @"narrowing the document preview");
        MyPDFKitView *plain = LatePreview();
        TSApplyPreviewInversion(plain.documentView.enclosingScrollView, NO);
        plain.scaleFactor = 4;
        CheckLateBar(plain, NO, @"magnifying a light document preview");
        MyPDFKitView *twoUp = SpreadPreview(PagesOfWidths(410, 410), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(twoUp.documentView.enclosingScrollView, YES);
        NSScrollView *twoScroll = twoUp.documentView.enclosingScrollView;
        NSView *twoClip = twoScroll.contentView;
        check(twoClip != nil && GutterGray(twoScroll) >= 0 && !twoScroll.hasHorizontalScroller, @"Two Pages starts without a horizontal scroller");
        ChooseTwoPages(twoUp);
        CGFloat twoGray = GutterGray(twoUp.documentView.enclosingScrollView);
        check(twoUp.documentView.enclosingScrollView.contentView == twoClip && twoGray >= 0 && twoGray < 0.35, @"Two Pages keeps the clip view and the area around the pages");
        CheckLateBar(twoUp, YES, @"choosing Two Pages from the document context menu");
        MyPDFKitView *twoUpPlain = SpreadPreview(PagesOfWidths(410, 410), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(twoUpPlain.documentView.enclosingScrollView, NO);
        ChooseTwoPages(twoUpPlain);
        CheckLateBar(twoUpPlain, NO, @"choosing Two Pages on a light document preview");
        MyPDFKitView *turned = SpreadPreview(PagesOfWidths(410, 1100), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(turned.documentView.enclosingScrollView, YES);
        check(!turned.documentView.enclosingScrollView.hasHorizontalScroller, @"the next page starts without a horizontal scroller");
        [turned goToNextPage:nil];
        CheckLateBar(turned, YES, @"turning to a wider page");
        MyPDFKitView *across = SpreadPreview(PagesOfWidths(410, 410), kPDFDisplaySinglePageContinuous);
        TSApplyPreviewInversion(across.documentView.enclosingScrollView, YES);
        check(!across.documentView.enclosingScrollView.hasHorizontalScroller, @"a vertical row starts without a horizontal scroller");
        across.displayDirection = kPDFDisplayDirectionHorizontal;
        CheckLateBar(across, YES, @"laying the pages in a row");
        MyPDFKitView *outlined = SpreadPreview(PagesOfWidths(410, 1100), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(outlined.documentView.enclosingScrollView, YES);
        NSView *outlineClip = outlined.documentView.enclosingScrollView.contentView;
        check(!outlined.documentView.enclosingScrollView.hasHorizontalScroller, @"the outline starts without a horizontal scroller");
        ChooseOutline(outlined);
        check(outlined.documentView.enclosingScrollView.contentView == outlineClip, @"the outline keeps the clip view");
        CheckLateBar(outlined, YES, @"choosing a wider page from the outline");
        MyPDFKitView *outlinedPlain = SpreadPreview(PagesOfWidths(410, 1100), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(outlinedPlain.documentView.enclosingScrollView, NO);
        ChooseOutline(outlinedPlain);
        CheckLateBar(outlinedPlain, NO, @"choosing a wider page from the outline on a light preview");
        MyPDFKitView *linked = SpreadPreview(PagesOfWidths(410, 1100), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(linked.documentView.enclosingScrollView, YES);
        check(!linked.documentView.enclosingScrollView.hasHorizontalScroller, @"the link starts without a horizontal scroller");
        FollowLink(linked);
        CheckLateBar(linked, YES, @"following an internal link to a wider page");
        MyPDFKitView *linkedPlain = SpreadPreview(PagesOfWidths(410, 1100), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(linkedPlain.documentView.enclosingScrollView, NO);
        FollowLink(linkedPlain);
        CheckLateBar(linkedPlain, NO, @"following an internal link on a light preview");
        MyPDFKitView *rectangle = SpreadPreview(PagesOfWidths(410, 1100), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(rectangle.documentView.enclosingScrollView, YES);
        [rectangle goToRect:NSMakeRect(40, 35, 70, 10) onPage:[rectangle.document pageAtIndex:1]];
        CheckLateBar(rectangle, YES, @"jumping to a rectangle on a wider page");
        MyPDFKitView *direct = SpreadPreview(PagesOfWidths(410, 1100), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(direct.documentView.enclosingScrollView, YES);
        [direct goToDestination:WideDestination(direct)];
        CheckLateBar(direct, YES, @"going to a destination on a wider page");
        check(direct.canGoBack, @"the destination is in the back history");
        [direct goBack:nil];
        [direct goForward:nil];
        CheckLateBar(direct, YES, @"going forward to a wider page");
        MyPDFKitView *selected = SpreadPreview(TextPages(), kPDFDisplaySinglePage);
        TSApplyPreviewInversion(selected.documentView.enclosingScrollView, YES);
        PDFSelection *selection = [[selected.document pageAtIndex:1] selectionForRange:NSMakeRange(0, 4)];
        check(selection.string.length > 0, @"the wider page has text to select");
        [selected goToSelection:selection];
        CheckLateBar(selected, YES, @"jumping to a selection on a wider page");
        MyPDFKitView *rotated = SpreadPreview(TallPage(), kPDFDisplaySinglePage);
        TSPreviewWindow *host = [TSPreviewWindow new];
        host.pdf = rotated;
        rotated.myPDFWindow = host;
        TSApplyPreviewInversion(rotated.documentView.enclosingScrollView, YES);
        check(!rotated.documentView.enclosingScrollView.hasHorizontalScroller, @"rotation starts without a horizontal scroller");
        [rotated rotateClockwise:nil];
        CheckLateBar(rotated, YES, @"rotating the document preview");
        MyPDFKitView *rotatedPlain = SpreadPreview(TallPage(), kPDFDisplaySinglePage);
        TSPreviewWindow *plainHost = [TSPreviewWindow new];
        plainHost.pdf = rotatedPlain;
        rotatedPlain.myPDFWindow = plainHost;
        TSApplyPreviewInversion(rotatedPlain.documentView.enclosingScrollView, NO);
        [rotatedPlain rotateCounterclockwise:nil];
        CheckLateBar(rotatedPlain, NO, @"rotating a light document preview");

        // Continuous reading. The wheel and a typeset reload create page views after the choice.
        NSWindow *readingWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 520)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        MyPDFKitView *reading = [[MyPDFKitView alloc] initWithFrame:readingWindow.contentView.bounds];
        reading.autoScales = NO;
        reading.displayMode = kPDFDisplaySinglePageContinuous;
        reading.document = ManyPages();
        [readingWindow.contentView addSubview:reading];
        [reading layoutSubtreeIfNeeded];
        reading.scaleFactor = 1;
        [reading goToFirstPage:nil];
        if (reading.documentView.subviews.count == 0) reading.scaleFactor = 1.5;
        TSApplyPreviewInversion(reading.documentView.enclosingScrollView, YES);
        NSSet *seen = PagePointers(reading);
        TurnWheel(reading);
        Settle();
        BOOL created = NO;
        for (NSView *child in reading.documentView.subviews)
            if ([NSStringFromClass(child.class) containsString:@"Page"] &&
                ![seen containsObject:[NSValue valueWithPointer:(__bridge void *)child]]) created = YES;
        check(created, @"scrolling the document preview creates a page view");
        CheckReadingPages(reading, YES, @"scrolling the document preview", 0.55);
        TSApplyPreviewInversion(reading.documentView.enclosingScrollView, NO);
        reading.document = ManyPages();
        CheckPagesLightAsTheyCome(reading, NO, @"replacing the document preview");
        CheckReadingPages(reading, NO, @"replacing the document preview", 0);
        TSApplyPreviewInversion(reading.documentView.enclosingScrollView, YES);
        NSString *typesetPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"texshop-document-reload.pdf"];
        NSData *typesetData = [ManyPages() dataRepresentation];
        check([typesetData writeToFile:typesetPath atomically:YES], @"the typeset PDF is written");
        PDFDocument *typeset = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:typesetPath]];
        check(typeset.pageCount == 12, @"typesetting reload reads the new PDF");
        reading.document = typeset;
        CheckPagesLightAsTheyCome(reading, YES, @"reloading the document preview after typesetting");
        CheckReadingPages(reading, YES, @"reloading the document preview after typesetting", 0);
        CheckPageOverlays(reading);
        CheckWatchCloses();
        printf("PASS: %d preview window chrome checks\n", checks);
    }
    return 0;
}
'''
program = program.replace('HEADER', header).replace('VIEWMETHODS', view_text)
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='texshop-preview-chrome-') as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    (temp / 'TSPreviewPageOverlay.m').write_text(overlay_source, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I', str(root / 'Tests'), *include_args(root),
                    '-framework', 'Cocoa', '-framework', 'Quartz', str(temp / 'test.m'), str(temp / 'TSPreviewPageOverlay.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    (temp / 'home/Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(temp / 'test')], capture_output=True, text=True, timeout=60,
                            env=dict(os.environ, HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home')))
    if args.mutation:
        assert result.returncode == 1 and 'FAIL:' in result.stderr, result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    elif result.returncode:
        raise SystemExit(result.stdout + result.stderr)
    else:
        print(result.stdout, end='')
