#!/usr/bin/env python3
"""The theme's Preview color is the paper of pages shown light (Issue #39), and the
drawer follows the Appearance toolbar item (Issue #79). The mark of the sync and the
background of copied images are those of the theme of the Preview's own document.

Compiles the production drawing and paper methods of MyPDFKitView into a small PDFView
with the state they use, and the production OverView, then checks without showing a
window: the paper of light pages on screen in Light, System and dark windows, white paper
inverted for pages shown dark, nothing added to printing, rotated and cropped pages, redrawing
only when the paper changes, the magnifying glass, and two Previews whose documents have
different themes: each draws the sync mark and the background of copies in its own colors. The drawer's window takes Light or
Dark from the Appearance item and nothing for System, also when that window is made only as
the drawer opens; the drawer is a stand-in whose content view is in a window never shown.
Defaults stay in memory.
"""
from pathlib import Path
import argparse, os, re, subprocess, tempfile
from source_tree import include_args

MUTATIONS = {
    'no-screen-fill': ('MyPDFKitView.m', 'TSFillPreviewPaper(NSGraphicsContext.currentContext.CGContext, page, self.displayBox, self.previewPaperColor);', ';'),
    'paper-while-dark': ('TSPreviewAppearance.h', 'return TSPreviewShouldInvert(mode, systemAppearance) ? nil : themeColor;', 'return themeColor;'),
    'inversion-keeps-paper': ('MyPDFKitView.m', '    [self updatePreviewPaperColor];\n    [self updateDrawerAppearance];', '    [self updateDrawerAppearance];'),
    'redraw-always': ('MyPDFKitView.m', '    if (old == paper || [old isEqual:paper]) return;\n    self.previewPaperColor = paper;', '    self.previewPaperColor = paper;'),
    'window-theme-ignored': ('MyPDFKitView.m', 'fromDictionary:theme isWindowDark:dark];', 'fromDictionary:liteColors isWindowDark:NO];'),
    'document-theme-ignored': ('MyPDFKitView.m', 'NSDictionary *theme = self.myDocument ? [self.myDocument themeColorsForDark:dark] : (dark ? darkColors : liteColors);\n    NSColor *themeColor',
                               'NSDictionary *theme = dark ? darkColors : liteColors;\n    NSColor *themeColor'),
    'unrotated-fill': ('TSPreviewAppearance.h', '    CGContextConcatCTM(context, [page transformForBox:box]);\n', ''),
    'drawer-ignored': ('MyPDFKitView.m', '    [self updateDrawerAppearance];\n    _updatingPreviewAppearance = NO;', '    _updatingPreviewAppearance = NO;'),
    'drawer-system-light': ('MyPDFKitView.m', ': mode == TSPreviewAppearanceDark ? NSAppearanceNameDarkAqua : nil;', ': mode == TSPreviewAppearanceDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;'),
    'drawer-open-ignored': ('MyPDFKitView.m', '    if (notification.object == _drawer) [self updateDrawerAppearance];', '    (void)notification;'),
    'document-appearance-ignored': ('MyPDFKitView.m', 'return self.myDocument ? [self.myDocument previewAppearanceMode] : [SUD integerForKey:TSPreviewAppearanceModeKey];',
                                    'return [SUD integerForKey:TSPreviewAppearanceModeKey];'),
    # The sync mark and the background of copies are those of the document, not of the document themed last.
    'sync-mark-of-last-themed': ('MyPDFKitView.m', '            myColor = self.myDocument.previewDirectSyncColor;\n        \n\t\t[myColor set];',
                                 '            myColor = LastSyncColor;\n        \n\t\t[myColor set];'),
    'context-sync-mark-of-last-themed': ('MyPDFKitView.m', '            myColor = self.myDocument.previewDirectSyncColor;\n        \n        [myColor set];',
                                         '            myColor = LastSyncColor;\n        \n        [myColor set];'),
    'copy-background-of-last-themed': ('MyPDFKitView.m', '            backColor = self.myDocument.imageBackgroundColor;\n            [backColor set];',
                                       '            backColor = LastImageBackground;\n            [backColor set];'),
    'lens-white': ('OverView.m', '[(self.magnifiedPaperColor ?: [NSColor whiteColor]) set];', '[[NSColor whiteColor] set];'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
texts = {name: (root/'Sources/Preview'/name).read_text(encoding='utf-8', errors='replace')
         for name in ('MyPDFKitView.m', 'TSPreviewAppearance.h', 'OverView.m')}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    assert texts[name].count(old) == 1, args.mutation
    texts[name] = texts[name].replace(old, new)

# Wiring outside the compiled methods: a theme change and the magnifying glass.
color = (root/'Sources/Editor/TSDocument-Color.m').read_text(encoding='utf-8', errors='replace')
change = color[color.index('- (void) changeColorsUsingDictionary:'):color.index('- (void) changeColorsFromNotification:')]
assert '[self.myPDFKitView updatePreviewPaperColor];' in change and '[self.myPDFKitView2 updatePreviewPaperColor];' in change, 'theme changes reach both preview parts'
assert 'PreviewBackgroundColor' not in color, 'no process-wide preview color'
observe = texts['MyPDFKitView.m']
observe = observe[observe.index('- (void)observePreviewAppearance'):observe.index('- (void)previewAppearanceDefaultsChanged:')]
assert re.search(r'addObserver:self selector:@selector\(previewDrawerWillOpen:\)\s*name:NSDrawerWillOpenNotification', observe), 'the drawer is set as it opens'
glass = (root/'Sources/Preview/MyPDFKitView-Magnification.m').read_text(encoding='utf-8', errors='replace')
assert '[[self overView] setMagnifiedPaperColor: self.previewPaperColor];' in glass, 'the document glass takes the paper'

def method(source, signature, after=None):
    start = source.index(signature, source.index(after) if after else 0)
    following = [i for i in (source.find('\n- (', start + 1), source.find('\n@end', start + 1)) if i > 0]
    return source[start:source.rindex('\n}', start, min(following)) + 2]

view = texts['MyPDFKitView.m']
methods = '\n'.join([
    method(view, '- (void)drawPage:(PDFPage *)page\n', after='- (void)previewBackgroundChange:'),
    method(view, '- (void)drawPage:(PDFPage *)page toContext:(CGContextRef)context'),
    method(view, '- (void)applyDarkModeInversionFilter'),
    method(view, '- (void)removeDarkModeInversionFilter'),
    method(view, '- (void)updateDarkModeInversion'),
    method(view, '- (NSInteger)previewAppearanceMode'),
    method(view, '- (BOOL)themeIsDark'),
    method(view, '- (void)updatePreviewPaperColor'),
    method(view, '- (void)updateDrawerAppearance'),
    method(view, '- (void)previewDrawerWillOpen:(NSNotification *)notification'),
])
overview = texts['OverView.m']
overview = overview.replace('#import "OverView.h"', '#import "OverView.h"\n#import "TSMagnifyingGlass.h"', 1) if 'TSMagnifyingGlass.h' not in overview else overview
# The appearance header is included once, above, so that its mutations reach the glass too.
overview = overview.replace('#import "TSPreviewAppearance.h"\n', '', 1)

program = r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TestAppKitIsolation.h"
#import "TSPDFScreenRendering.h"
#import "TSPreviewSplitDivider.h"
// The outlines of the page boxes (stand-ins in PageBoxOutlineStubs.m; run-preview-page-box.py).
#import "TSPreviewPageBox.h"
#define MOJAVEORHIGHER 1
APPEARANCE
@interface MemoryDefaults : NSUserDefaults
@property (nonatomic, strong) NSMutableDictionary *values;
@end
@implementation MemoryDefaults
- (instancetype)init { self = [super init]; if (self) _values = [NSMutableDictionary dictionary]; return self; }
- (NSInteger)integerForKey:(NSString *)key { return [self.values[key] integerValue]; }
- (BOOL)boolForKey:(NSString *)key { return [self.values[key] boolValue]; }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { self.values[key] = @(value); }
@end
static MemoryDefaults *SUD;
static NSString *PdfColorMapKey = @"PdfColorMap", *InterpolationValueKey = @"InterpolationValue";
// What colors kept for the whole application would hold: those of the document themed last.
static NSColor *LastSyncColor, *LastImageBackground;
static NSDictionary *liteColors, *darkColors;
@interface TSColorSupport : NSObject
+ (instancetype)sharedInstance;
- (NSColor *)opaqueColorForKey:(NSString *)key fromDictionary:(NSDictionary *)theme isWindowDark:(BOOL)dark;
@end
@implementation TSColorSupport
+ (instancetype)sharedInstance { static id shared; if (!shared) shared = [self new]; return shared; }
- (NSColor *)opaqueColorForKey:(NSString *)key fromDictionary:(NSDictionary *)theme isWindowDark:(BOOL)dark
{ return theme[key] ?: (dark ? NSColor.blackColor : NSColor.whiteColor); }
@end
@interface DocumentFixture : NSObject
@property BOOL useConTeXtSyncParser;
@property NSInteger syncWithOvals;
@property (strong) NSDictionary *ownTheme;   // Source › Theme (Issue #84)
@property (strong) NSColor *imageBackgroundColor, *previewDirectSyncColor;   // set with the theme's colors
@property (strong) NSNumber *ownAppearance;  // the Appearance of a document with a theme of its own
- (NSDictionary *)themeColorsForDark:(BOOL)dark;
- (NSInteger)previewAppearanceMode;
@property NSInteger noteStyles;
- (void)annotationNoteStyleChanged:(NSNotification *)notification;
@end
@implementation DocumentFixture
- (void)annotationNoteStyleChanged:(NSNotification *)notification { self.noteStyles++; }
- (NSDictionary *)themeColorsForDark:(BOOL)dark { return self.ownTheme ?: (dark ? darkColors : liteColors); }
- (NSInteger)previewAppearanceMode { return self.ownAppearance ? self.ownAppearance.integerValue : [SUD integerForKey:TSPreviewAppearanceModeKey]; }
@end
// A drawer whose content view is in a window that is never shown.
@interface StandInDrawer : NSDrawer
@property (strong) NSView *content;
@end
@implementation StandInDrawer
- (NSView *)contentView { return self.content; }
@end
@interface MyPDFKitView : PDFView {
    @public NSDrawer *_drawer;
    BOOL _pdfViewReady, _updatingPreviewAppearance;
    NSInteger pageIndexForMark; NSRect pageBoundsForMark; BOOL drawMark, oldSync;
    NSRect syncRect[200]; int numberSyncRect;
}
@property (strong) DocumentFixture *myDocument;
@property NSInteger redraws;
@property (atomic, strong, readonly) NSColor *previewPaperColor;
- (BOOL)themeIsDark;
- (void)updatePreviewPaperColor;
- (void)updateDarkModeInversion;
- (void)previewDrawerWillOpen:(NSNotification *)notification;
@end
@interface MyPDFKitView ()
@property (atomic, strong, readwrite) NSColor *previewPaperColor;
@end
@implementation MyPDFKitView
- (instancetype)initWithFrame:(NSRect)frame { self = [super initWithFrame:frame]; if (self) { _pdfViewReady = YES; _myDocument = [DocumentFixture new]; } return self; }
- (void)drawDotsForPage:(NSInteger)page atPoint:(NSPoint)point {}
- (BOOL)annotationDrawPage:(PDFPage *)page { return NO; }
- (void)setNeedsDisplay:(BOOL)flag { if (flag) self.redraws++; [super setNeedsDisplay:flag]; }
METHODS
@end
OVERVIEW
static int checks;
static void check(BOOL ok, NSString *message) { checks++; if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); } }
static NSColor *orange, *purple;
// Like TeX output: a transparent page with a black mark near its lower left corner.
static PDFDocument *texDocument(NSInteger rotation, BOOL cropped) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 400, 600); CGContextRef pdf = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(pdf, NULL); CGContextSetRGBFillColor(pdf, 0, 0, 0, 1); CGContextFillRect(pdf, CGRectMake(60, 60, 20, 20));
    CGPDFContextEndPage(pdf); CGPDFContextClose(pdf); CGContextRelease(pdf); CGDataConsumerRelease(consumer);
    PDFDocument *document = [[PDFDocument alloc] initWithData:data];
    PDFPage *page = [document pageAtIndex:0];
    page.rotation = rotation;
    if (cropped) [page setBounds:NSMakeRect(50, 50, 300, 400) forBox:kPDFDisplayBoxCropBox];
    return document;
}
static NSBitmapImageRep *screen(MyPDFKitView *view) {
    PDFPage *page = [view.document pageAtIndex:0];
    NSRect box = [page boundsForBox:view.displayBox];
    BOOL turned = page.rotation % 180 != 0;
    NSInteger width = turned ? NSHeight(box) : NSWidth(box), height = turned ? NSWidth(box) : NSHeight(box);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    check(context.isDrawingToScreen, @"a bitmap is drawn as the screen is");
    [view drawPage:page toContext:context.CGContext];
    return rep;
}
static BOOL same(NSColor *a, NSColor *b) {
    if (!a || !b) return a == b;
    a = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; b = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return a.alphaComponent > .99 && fabs(a.redComponent-b.redComponent) < .03 && fabs(a.greenComponent-b.greenComponent) < .03 && fabs(a.blueComponent-b.blueComponent) < .03;
}
static NSColor *at(NSBitmapImageRep *rep, NSInteger x, NSInteger y) { return [rep colorAtX:x y:rep.pixelsHigh - 1 - y]; }
static NSColor *printedPaper(MyPDFKitView *view) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 400, 600); CGContextRef pdf = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(pdf, NULL); [view drawPage:[view.document pageAtIndex:0] toContext:pdf]; CGPDFContextEndPage(pdf);
    CGPDFContextClose(pdf); CGContextRelease(pdf); CGDataConsumerRelease(consumer);
    NSImage *image = [[NSImage alloc] initWithData:data];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:40 pixelsHigh:60
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [image drawInRect:NSMakeRect(0, 0, 40, 60)]; [NSGraphicsContext restoreGraphicsState];
    return [rep colorAtX:20 y:20];
}
static BOOL printedOpaque(MyPDFKitView *view) { return printedPaper(view).alphaComponent > .5; }
// The colors of a theme reach a document, as -[TSDocument changeColorsUsingDictionary:] sets them.
static void theme(MyPDFKitView *view, NSColor *sync, NSColor *background) {
    view.myDocument.previewDirectSyncColor = sync; view.myDocument.imageBackgroundColor = background;
    LastSyncColor = sync; LastImageBackground = background;
}
// The sync marks a rectangle of the page.
static void mark(MyPDFKitView *view) {
    view->drawMark = YES; view->oldSync = NO; view->pageIndexForMark = 0; view->numberSyncRect = 1; view->syncRect[0] = NSMakeRect(200, 300, 40, 20);
}
int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    SUD = [MemoryDefaults new];
    orange = [NSColor colorWithSRGBRed:1 green:.6 blue:.2 alpha:1]; purple = [NSColor colorWithSRGBRed:.5 green:.3 blue:.9 alpha:1];
    liteColors = @{@"PreviewBackground": orange}; darkColors = @{@"PreviewBackground": purple};
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    MyPDFKitView *view = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 500, 700)];
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    view.document = texDocument(0, NO);

    // Light pages take the theme of the window's appearance.
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    NSInteger redraws = view.redraws; [view updateDarkModeInversion];
    check(same(view.previewPaperColor, orange) && view.redraws > redraws, @"Light pages: the light theme's paper, and the pages are drawn again");
    redraws = view.redraws; [view updatePreviewPaperColor]; [view updateDarkModeInversion];
    check(view.redraws == redraws, @"Pages are not drawn again while the paper stays the same");
    NSBitmapImageRep *rep = screen(view);
    check(same(at(rep, 5, 300), orange) && same(at(rep, 395, 595), orange), @"The page is filled with the paper on screen");
    check(same(at(rep, 70, 70), NSColor.blackColor), @"The page is drawn over its paper");
    check(!printedOpaque(view), @"Printing and PDF copies keep the page transparent");

    // Pages shown dark are drawn on white, not on the theme's paper, and inverted as they are drawn.
    [SUD setInteger:TSPreviewAppearanceDark forKey:TSPreviewAppearanceModeKey];
    redraws = view.redraws; [view updateDarkModeInversion];
    check(view.previewPaperColor == nil && view.redraws > redraws, @"Dark pages have no theme paper, and are drawn again");
    rep = screen(view);
    NSColor *darkPaper = [at(rep, 5, 300) colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    check(darkPaper.alphaComponent > .99 && fabs(darkPaper.redComponent * 255 - 45) <= 2 &&
          fabs(darkPaper.greenComponent * 255 - 45) <= 2 && fabs(darkPaper.blueComponent * 255 - 45) <= 2,
          @"Dark pages are drawn on white paper and inverted, not on the theme's paper");
    NSColor *darkInk = [at(rep, 70, 70) colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    check(darkInk.redComponent > .9 && darkInk.greenComponent > .9, @"Black text of a dark page is drawn light");

    // System follows the system's appearance; the paper follows the window's.
    [SUD setInteger:TSPreviewAppearanceSystem forKey:TSPreviewAppearanceModeKey];
    [view updateDarkModeInversion];
    check(same(view.previewPaperColor, orange), @"System in a light system: light theme's paper");
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [view updateDarkModeInversion];
    check(view.previewPaperColor == nil, @"System in a dark system: no paper");
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [view updateDarkModeInversion];
    check(same(view.previewPaperColor, purple), @"Light pages in a dark window: the dark theme's paper");

    // A changed theme reaches the paper.
    liteColors = @{@"PreviewBackground": NSColor.greenColor};
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    redraws = view.redraws; [view updatePreviewPaperColor];
    check(same(view.previewPaperColor, NSColor.greenColor) && view.redraws > redraws, @"An edited theme is drawn");

    // A theme of the document's own (Source › Theme) gives the paper, in either appearance.
    view.myDocument.ownTheme = @{@"PreviewBackground": NSColor.blueColor};
    [view updatePreviewPaperColor];
    check(same(view.previewPaperColor, NSColor.blueColor), @"The document's own theme gives the paper");
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [view updatePreviewPaperColor];
    check(same(view.previewPaperColor, NSColor.blueColor), @"The document's own theme gives the paper in a dark window too");
    view.myDocument.ownTheme = nil;
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [view updatePreviewPaperColor];

    // A document with a theme of its own has its own Appearance: Settings' choice does not reach its pages.
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    view.myDocument.ownAppearance = @(TSPreviewAppearanceDark);
    [view updateDarkModeInversion];
    check(view.previewPaperColor == nil && TSPreviewPagesInverted(view), @"The document's own Dark: pages dark while Settings says Light");
    view.myDocument.ownAppearance = @(TSPreviewAppearanceLight);
    [SUD setInteger:TSPreviewAppearanceDark forKey:TSPreviewAppearanceModeKey];
    [view updateDarkModeInversion];
    check(same(view.previewPaperColor, NSColor.greenColor) && !TSPreviewPagesInverted(view), @"The document's own Light: pages light with paper while Settings says Dark");
    view.myDocument.ownAppearance = nil;
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    [view updateDarkModeInversion];

    // Rotated and cropped pages are filled exactly where they are drawn.
    view.document = texDocument(90, YES);
    rep = screen(view);
    check(rep.pixelsWide == 400 && rep.pixelsHigh == 300, @"Rotated cropped fixture");
    for (NSArray *point in @[@[@2, @2], @[@397, @2], @[@2, @297], @[@397, @297], @[@200, @150]])
        check(same(at(rep, [point[0] integerValue], [point[1] integerValue]), NSColor.greenColor), @"Rotated cropped page is filled to its corners");

    // The magnifying glass shows the same paper.
    OverView *lens = [[OverView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    [lens setDrawMagnifiedImage:YES]; [lens setSelectionRect:NSMakeRect(50, 50, 100, 100)];
    lens.magnifiedPaperColor = view.previewPaperColor;
    NSBitmapImageRep *glass = [lens bitmapImageRepForCachingDisplayInRect:lens.bounds];
    [lens cacheDisplayInRect:lens.bounds toBitmapImageRep:glass];
    check(same([glass colorAtX:glass.pixelsWide/2 y:glass.pixelsHigh/2], NSColor.greenColor), @"The lens has the preview's paper");
    // The drawer follows the Appearance item: Light and Dark, and System leaves it to macOS (#79).
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    StandInDrawer *drawer = [[StandInDrawer alloc] initWithContentSize:NSMakeSize(200, 400) preferredEdge:NSMinXEdge];
    drawer.content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
    view->_drawer = drawer;
    [SUD setInteger:TSPreviewAppearanceDark forKey:TSPreviewAppearanceModeKey];
    [view updateDarkModeInversion];  // a drawer whose window is not made yet is left alone
    NSWindow *drawerWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 400)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    drawerWindow.releasedWhenClosed = NO;
    [drawerWindow.contentView addSubview:drawer.content];
    StandInDrawer *otherDrawer = [[StandInDrawer alloc] initWithContentSize:NSMakeSize(200, 400) preferredEdge:NSMinXEdge];
    [view previewDrawerWillOpen:[NSNotification notificationWithName:NSDrawerWillOpenNotification object:otherDrawer]];
    check(drawerWindow.appearance == nil, @"Another window's drawer opening does not set this drawer");
    [view previewDrawerWillOpen:[NSNotification notificationWithName:NSDrawerWillOpenNotification object:drawer]];
    check([drawerWindow.appearance.name isEqualToString:NSAppearanceNameDarkAqua], @"Dark: the drawer is dark when it opens");
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [view updateDarkModeInversion];
    check([drawerWindow.appearance.name isEqualToString:NSAppearanceNameAqua], @"Light: the drawer is light in a dark system");
    [SUD setInteger:TSPreviewAppearanceSystem forKey:TSPreviewAppearanceModeKey];
    [view updateDarkModeInversion];
    check(drawerWindow.appearance == nil, @"System: the drawer follows macOS again");
    [SUD setInteger:TSPreviewAppearanceDark forKey:TSPreviewAppearanceModeKey];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [view updateDarkModeInversion];
    check([drawerWindow.effectiveAppearance.name isEqualToString:NSAppearanceNameDarkAqua], @"Dark: the drawer is dark in a light system");
    view.myDocument.ownAppearance = @(TSPreviewAppearanceLight);
    [view updateDarkModeInversion];
    check([drawerWindow.appearance.name isEqualToString:NSAppearanceNameAqua], @"The drawer follows the document's own Appearance, not Settings'");
    view.myDocument.ownAppearance = nil;

    // Two Previews whose documents have different themes: each draws the sync mark, and the background of copies with
    // the colors of the theme on, in the colors of its own document, whichever was themed last.
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    view.document = texDocument(0, NO);
    [view updateDarkModeInversion];
    MyPDFKitView *other = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 500, 700)];
    other.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    other.document = texDocument(0, NO);
    [other updateDarkModeInversion];
    NSColor *teal = [NSColor colorWithSRGBRed:0 green:.6 blue:.6 alpha:1], *rose = [NSColor colorWithSRGBRed:.9 green:.3 blue:.5 alpha:1];
    NSColor *sand = [NSColor colorWithSRGBRed:.9 green:.8 blue:.6 alpha:1], *navy = [NSColor colorWithSRGBRed:.1 green:.1 blue:.4 alpha:1];
    theme(view, teal, sand); theme(other, rose, navy);
    mark(view); mark(other);
    check(same(at(screen(view), 220, 310), teal) && same(at(screen(other), 220, 310), rose),
          @"Each Preview draws the sync mark in the color of its own document's theme");
    view.myDocument.useConTeXtSyncParser = YES; other.myDocument.useConTeXtSyncParser = YES;
    check(same(at(screen(view), 220, 310), teal) && same(at(screen(other), 220, 310), rose),
          @"Each Preview draws the mark of the ConTeXt sync in the color of its own document's theme");
    view.myDocument.useConTeXtSyncParser = NO; other.myDocument.useConTeXtSyncParser = NO;
    view->drawMark = NO; other->drawMark = NO;
    check(!printedOpaque(view) && !printedOpaque(other), @"Copies stay transparent without the colors of the theme");
    SUD.values[PdfColorMapKey] = @YES;
    check(same(printedPaper(view), sand) && same(printedPaper(other), navy),
          @"With the colors of the theme, each Preview fills its copies with the background of its own document's theme");
    theme(view, rose, navy); theme(other, teal, sand);
    mark(view); mark(other);
    check(same(at(screen(view), 220, 310), rose) && same(at(screen(other), 220, 310), teal)
          && same(printedPaper(view), navy) && same(printedPaper(other), sand), @"Changed themes reach the mark and the copies of both Previews");
    [SUD.values removeObjectForKey:PdfColorMapKey];
    printf("PASS: %d preview paper checks\n", checks);
} return 0; }
'''
program = program.replace('APPEARANCE', texts['TSPreviewAppearance.h']).replace('METHODS', methods).replace('OVERVIEW', overview)
with tempfile.TemporaryDirectory(prefix='texshop-preview-paper-') as temp:
    temp = Path(temp)
    (temp/'test.m').write_text(program, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I', str(root/'Tests'), *include_args(root),
                    '-framework', 'Cocoa', '-framework', 'Quartz', str(temp/'test.m'), str(root/'Tests/PageBoxOutlineStubs.m'),
                    str(root/'Tests/LinkPreviewViewStub.m'), '-o', str(temp/'test')], check=True)
    (temp/'home/Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(temp/'test')], capture_output=True, text=True, timeout=60,
                            env=dict(os.environ, HOME=str(temp/'home'), CFFIXED_USER_HOME=str(temp/'home')))
    if args.mutation:
        assert result.returncode == 1 and 'FAIL:' in result.stderr, result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    else:
        if result.returncode: raise SystemExit(result.stdout + result.stderr)
        print(result.stdout.strip())
