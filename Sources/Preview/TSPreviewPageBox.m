#import "TSPreviewPageBox.h"
#import "MyPDFKitView.h"
#import "TSDocument.h"
#import "TSPreviewWindow.h"
#import "TSLinkPreviewView.h"
#import "OverView.h"
#import "TSPreviewAppearance.h"
#import "TSThemeSystemColor.h"
#import <objc/runtime.h>

static const PDFDisplayBox TSPageBoxes[] = {
    kPDFDisplayBoxMediaBox, kPDFDisplayBoxCropBox, kPDFDisplayBoxBleedBox, kPDFDisplayBoxTrimBox, kPDFDisplayBoxArtBox };

NSString *TSPageBoxName(PDFDisplayBox box)
{
    switch (box) {
        case kPDFDisplayBoxMediaBox: return @"MediaBox";
        case kPDFDisplayBoxCropBox: return @"CropBox";
        case kPDFDisplayBoxBleedBox: return @"BleedBox";
        case kPDFDisplayBoxTrimBox: return @"TrimBox";
        case kPDFDisplayBoxArtBox: return @"ArtBox";
    }
    return @"CropBox";
}

static NSColor *TSPageBoxColor(CGFloat red, CGFloat green, CGFloat blue)
{
    return [NSColor colorWithSRGBRed:red / 255.0 green:green / 255.0 blue:blue / 255.0 alpha:1];
}

NSColor *TSPageBoxOutlineColor(PDFDisplayBox box, BOOL darkGround)
{
    switch (box) {
        case kPDFDisplayBoxMediaBox: return TSPageBoxColor(0xE0, 0x00, 0xE0);
        case kPDFDisplayBoxCropBox: return darkGround ? TSPageBoxColor(0xFF, 0xFF, 0xFF) : TSPageBoxColor(0, 0, 0);
        case kPDFDisplayBoxBleedBox: return TSPageBoxColor(0x00, 0x00, 0xE0);
        case kPDFDisplayBoxTrimBox: return TSPageBoxColor(0x00, 0xA0, 0x00);
        case kPDFDisplayBoxArtBox: return TSPageBoxColor(0xE0, 0x00, 0x00);
    }
    return TSPageBoxColor(0, 0, 0);
}

BOOL TSPageBoxDarkGround(PDFView *view, NSColor *paper)
{
    if (TSPreviewPagesInverted(view)) return YES;
    CGFloat luminance = TSThemeLuminance(paper);
    return luminance >= 0 && luminance < 0.5;
}

static NSColor *TSPageBoxPaperOf(PDFView *view)
{
    return [view isKindOfClass:MyPDFKitView.class] ? ((MyPDFKitView *)view).previewPaperColor : nil;
}

NSImage *TSPageBoxIcon(void)
{
    static NSImage *icon;
    if (icon) return icon;
    icon = [NSImage imageWithSize:NSMakeSize(22, 20) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        [NSColor.blackColor setStroke];
        // The page, with the stroke of the Page Layout icons.
        NSRect page = NSMakeRect(6.5, 4.5, 9, 11);
        NSBezierPath *sheet = [NSBezierPath bezierPathWithRect:page];
        sheet.lineWidth = 1.2;
        sheet.lineJoinStyle = NSLineJoinStyleRound;
        [sheet stroke];
        // Crop marks: an L at each corner, outside the page, in line with its edges.
        CGFloat gap = 1.2, length = 3.2;
        NSBezierPath *marks = [NSBezierPath bezierPath];
        for (int i = 0; i < 4; i++) {
            CGFloat x = (i & 1) ? NSMaxX(page) : NSMinX(page);
            CGFloat y = (i & 2) ? NSMaxY(page) : NSMinY(page);
            CGFloat dx = (i & 1) ? 1 : -1, dy = (i & 2) ? 1 : -1;
            [marks moveToPoint:NSMakePoint(x + dx * gap, y)];
            [marks lineToPoint:NSMakePoint(x + dx * (gap + length), y)];
            [marks moveToPoint:NSMakePoint(x, y + dy * gap)];
            [marks lineToPoint:NSMakePoint(x, y + dy * (gap + length))];
        }
        marks.lineWidth = 0.9;
        marks.lineCapStyle = NSLineCapStyleRound;
        [marks stroke];
        // Two lines of text on the page.
        NSBezierPath *text = [NSBezierPath bezierPath];
        [text moveToPoint:NSMakePoint(8.6, 8)];
        [text lineToPoint:NSMakePoint(13.4, 8)];
        [text moveToPoint:NSMakePoint(8.6, 10.6)];
        [text lineToPoint:NSMakePoint(12.2, 10.6)];
        text.lineWidth = 0.9;
        text.lineCapStyle = NSLineCapStyleRound;
        [text stroke];
        return YES;
    }];
    icon.template = YES;
    return icon;
}

NSImage *TSPageBoxSwatch(PDFDisplayBox box, BOOL darkGround)
{
    static NSMutableDictionary<NSString *, NSImage *> *swatches;
    if (!swatches) swatches = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%ld %d", (long)box, darkGround && box == kPDFDisplayBoxCropBox];
    NSImage *swatch = swatches[key];
    if (swatch) return swatch;
    NSColor *color = TSPageBoxOutlineColor(box, darkGround);
    swatch = [NSImage imageWithSize:NSMakeSize(16, 12) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSBezierPath *outline = [NSBezierPath bezierPathWithRect:NSInsetRect(rect, 1.75, 1.75)];
        outline.lineWidth = 1.5;
        [color setStroke];
        [outline stroke];
        return YES;
    }];
    swatch.accessibilityDescription = TSPageBoxName(box);
    swatches[key] = swatch;
    return swatch;
}

static void TSPageBoxShowImage(NSMenuItem *item)
{
    // From macOS 27 AppKit usually hides the images of menu items; the samples tell the colors.
#if defined(MAC_OS_VERSION_27_0)   // SDKs before 27 do not have the setting
    if (item.image) {
        if (@available(macOS 27.0, *)) item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
    }
#else
    (void)item;
#endif
}

static NSString * const TSPageBoxHeadingPrefix = @"TSPreviewPageBox.heading.";

BOOL TSPageBoxIsHeading(NSMenuItem *item)
{
    return [item.identifier hasPrefix:TSPageBoxHeadingPrefix];
}

void TSPageBoxUpdateSwatches(NSMenu *menu, BOOL darkGround)
{
    for (NSMenuItem *item in menu.itemArray) {
        if (item.action != NSSelectorFromString(@"togglePreviewBoxOutline:") || !TSPageBoxTagIsValid(item.tag)) continue;
        NSImage *swatch = TSPageBoxSwatch(TSPageBoxForTag(item.tag), darkGround);
        if (item.image != swatch) item.image = swatch;
        TSPageBoxShowImage(item);
    }
}

static NSMenu *TSPageBoxFindMenu(NSMenu *menu)
{
    SEL action = NSSelectorFromString(@"changePreviewDisplayBox:");
    for (NSMenuItem *item in menu.itemArray) {
        if (item.action == action) return menu;
        NSMenu *found = item.submenu ? TSPageBoxFindMenu(item.submenu) : nil;
        if (found) return found;
    }
    return nil;
}

NSMenu *TSPageBoxMainMenu(void)
{
    return NSApp.mainMenu ? TSPageBoxFindMenu(NSApp.mainMenu) : nil;
}

// The ground of the document a menu acts on: the toolbar's document, or the document the main
// menu's items go to.
@interface TSPageBoxMenuDelegate : NSObject <NSMenuDelegate>
@property (weak, nullable) TSDocument *document;
@end

@implementation TSPageBoxMenuDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu
{
    TSDocument *document = self.document;
    if (!document) {
        id target = [NSApp targetForAction:NSSelectorFromString(@"changePreviewDisplayBox:") to:nil from:nil];
        if ([target isKindOfClass:TSDocument.class]) document = target;
        else if ([target respondsToSelector:@selector(myDocument)]) document = [target performSelector:@selector(myDocument)];
    }
    BOOL dark = NO;
    if ([document isKindOfClass:TSDocument.class]) {
        MyPDFKitView *view = (MyPDFKitView *)[document pdfKitView];
        if (view) dark = TSPageBoxDarkGround(view, view.previewPaperColor);
    }
    TSPageBoxUpdateSwatches(menu, dark);
}
@end

static TSPageBoxMenuDelegate *TSPageBoxMainMenuDelegate;

void TSPageBoxInstallInMainMenu(NSMenu *mainMenu)
{
    NSMenu *menu = TSPageBoxFindMenu(mainMenu);
    if (!menu) return;
    for (NSInteger i = 0; i < menu.numberOfItems; i++) {
        NSMenuItem *item = [menu itemAtIndex:i];
        if (!TSPageBoxIsHeading(item) || item.isSectionHeader) continue;
        NSMenuItem *heading = [NSMenuItem sectionHeaderWithTitle:item.title];
        heading.identifier = item.identifier;
        [menu removeItemAtIndex:i];
        [menu insertItem:heading atIndex:i];
    }
    TSPageBoxUpdateSwatches(menu, NO);
    if (!TSPageBoxMainMenuDelegate) TSPageBoxMainMenuDelegate = [TSPageBoxMenuDelegate new];
    menu.delegate = TSPageBoxMainMenuDelegate;
}

NSMenuToolbarItem *TSPreviewPageBoxItem(id target)
{
    NSString *label = NSLocalizedStringFromTable(@"Page Box", @"ToolbarItems", @"");
    NSMenuToolbarItem *item = [[NSMenuToolbarItem alloc] initWithItemIdentifier:TSPreviewPageBoxToolbarID];
    item.label = label;
    item.paletteLabel = label;
    item.toolTip = label;
    item.image = TSPageBoxIcon();
    item.showsIndicator = YES;
    item.visibilityPriority = NSToolbarItemVisibilityPriorityUser;
    item.target = target;
    // The items, and the headings, of the main menu's submenu, in the language of the menus.
    NSMenu *source = TSPageBoxMainMenu();
    NSMenu *menu = [[NSMenu alloc] initWithTitle:label];
    if (source) {
        for (NSMenuItem *original in source.itemArray) {
            NSMenuItem *copy;
            if (original.isSeparatorItem) copy = NSMenuItem.separatorItem;
            else if (TSPageBoxIsHeading(original)) {
                copy = [NSMenuItem sectionHeaderWithTitle:original.title];
                copy.identifier = original.identifier;
            } else {
                copy = [[NSMenuItem alloc] initWithTitle:original.title action:original.action keyEquivalent:@""];
                copy.tag = original.tag;
                copy.target = target;
            }
            [menu addItem:copy];
        }
    } else {
        // Without the main menu's submenu, as in a test: the same items in English.
        [menu addItem:[NSMenuItem sectionHeaderWithTitle:@"Display Area"]];
        for (NSUInteger i = 0; i < 5; i++) {
            NSMenuItem *choice = [menu addItemWithTitle:TSPageBoxName(TSPageBoxes[i]) action:NSSelectorFromString(@"changePreviewDisplayBox:") keyEquivalent:@""];
            choice.tag = TSPageBoxTag(TSPageBoxes[i]);
            choice.target = target;
        }
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[NSMenuItem sectionHeaderWithTitle:@"Box Outlines"]];
        for (NSUInteger i = 0; i < 5; i++) {
            NSMenuItem *choice = [menu addItemWithTitle:TSPageBoxName(TSPageBoxes[i]) action:NSSelectorFromString(@"togglePreviewBoxOutline:") keyEquivalent:@""];
            choice.tag = TSPageBoxTag(TSPageBoxes[i]);
            choice.target = target;
        }
        [menu addItemWithTitle:@"Show All Box Outlines" action:NSSelectorFromString(@"showAllPreviewBoxOutlines:") keyEquivalent:@""].target = target;
        [menu addItemWithTitle:@"Hide All Box Outlines" action:NSSelectorFromString(@"hideAllPreviewBoxOutlines:") keyEquivalent:@""].target = target;
    }
    TSPageBoxUpdateSwatches(menu, NO);
    TSPageBoxMenuDelegate *delegate = [TSPageBoxMenuDelegate new];
    if ([target isKindOfClass:TSDocument.class]) delegate.document = target;
    menu.delegate = delegate;
    // The menu does not keep its delegate.
    objc_setAssociatedObject(menu, &TSPageBoxMainMenuDelegate, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    item.menu = menu;
    return item;
}

// Rounds a rectangle of the current context to whole pixels of the device.
static CGRect TSPageBoxOnPixels(CGContextRef context, CGRect rect)
{
    CGRect device = CGContextConvertRectToDeviceSpace(context, rect);
    device = CGRectStandardize(device);
    CGFloat minX = round(CGRectGetMinX(device)), minY = round(CGRectGetMinY(device));
    CGFloat maxX = round(CGRectGetMaxX(device)), maxY = round(CGRectGetMaxY(device));
    return CGRectStandardize(CGContextConvertRectToUserSpace(context, CGRectMake(minX, minY, maxX - minX, maxY - minY)));
}

void TSPageBoxStrokeOutlines(PDFView *view, PDFPage *page, NSView *target, NSUInteger mask, BOOL darkGround,
                             CGAffineTransform magnify)
{
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    if (!context || !mask || !page || !target) return;
    CGContextRef cg = context.CGContext;
    CGRect (^place)(NSRect) = ^CGRect(NSRect bounds) {
        NSRect inTarget = [target convertRect:[view convertRect:bounds fromPage:page] fromView:view];
        return CGRectApplyAffineTransform(NSRectToCGRect(inTarget), magnify);
    };
    // One point on screen, in the coordinates drawn in.
    CGFloat width = fabs([target convertSize:NSMakeSize(1, 1) fromView:nil].width);
    if (!(width > 0) || !isfinite(width)) return;
    CGRect shown = TSPageBoxOnPixels(cg, place(TSPageBoxEffectiveBounds(page, view.displayBox)));
    if (CGRectIsEmpty(shown)) return;
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, shown);
    CGContextSetShouldAntialias(cg, true);
    CGContextSetLineWidth(cg, width);
    CGContextSetLineJoin(cg, kCGLineJoinMiter);
    // Later boxes lie over earlier ones.
    for (NSUInteger i = 0; i < 5; i++) {
        PDFDisplayBox box = TSPageBoxes[i];
        if (!(mask & TSPageBoxOutlineBit(box))) continue;
        CGRect outline = TSPageBoxOnPixels(cg, place(TSPageBoxEffectiveBounds(page, box)));
        // The line lies inside the box, so that one at the edge of the box shown is seen.
        CGRect line = CGRectInset(outline, width / 2, width / 2);
        if (CGRectIsEmpty(line) || CGRectGetWidth(line) <= 0 || CGRectGetHeight(line) <= 0) continue;
        CGContextSetStrokeColorWithColor(cg, TSPageBoxOutlineColor(box, darkGround).CGColor);
        CGContextStrokeRect(cg, line);
    }
    CGContextRestoreGState(cg);
}

@interface TSPageBoxOutlineView () <TSPreviewInvertsItself>
@end

@implementation TSPageBoxOutlineView {
    NSUInteger _subviewCount;
}

static void *TSPageBoxOutlineViewKey = &TSPageBoxOutlineViewKey;

+ (TSPageBoxOutlineView *)outlineViewOfView:(PDFView *)view
{
    TSPageBoxOutlineView *outline = objc_getAssociatedObject(view, TSPageBoxOutlineViewKey);
    return outline.outlines ? outline : nil;
}

+ (void)showOutlines:(NSUInteger)mask inView:(PDFView *)view
{
    TSPageBoxOutlineView *outline = objc_getAssociatedObject(view, TSPageBoxOutlineViewKey);
    if (!mask || !view.documentView) {
        outline.outlines = 0;
        [outline removeFromSuperview];
        return;
    }
    if (!outline) {
        outline = [[TSPageBoxOutlineView alloc] initWithFrame:NSZeroRect];
        outline.pdfView = view;
        objc_setAssociatedObject(view, TSPageBoxOutlineViewKey, outline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    outline.outlines = mask;
    [outline takePlaceInDocumentView];
    [outline followVisibleRect];
    outline.needsDisplay = YES;
}

+ (void)hideInView:(PDFView *)view during:(void (NS_NOESCAPE ^)(void))block
{
    TSPageBoxOutlineView *outline = objc_getAssociatedObject(view, TSPageBoxOutlineViewKey);
    BOOL hidden = outline.hidden;
    outline.hidden = YES;
    @try {
        block();
    } @finally {
        outline.hidden = hidden;
    }
}

- (BOOL)isFlipped
{
    return self.superview ? self.superview.isFlipped : NO;
}

- (BOOL)isOpaque
{
    return NO;
}

- (NSView *)hitTest:(NSPoint)point
{
    (void)point;
    return nil;
}

- (BOOL)isAccessibilityElement
{
    return NO;
}

- (NSArray *)accessibilityChildren
{
    return @[];
}

- (void)resetCursorRects
{
}

// Above the pages and a selection rectangle, below the first link popup or magnifying glass.
- (void)takePlaceInDocumentView
{
    PDFView *view = self.pdfView;
    NSView *documentView = view.documentView;
    if (!documentView) return;
    NSArray<NSView *> *subviews = documentView.subviews;
    NSView *above = nil;
    for (NSView *subview in subviews) {
        if (subview == self) continue;
        if ([subview isKindOfClass:TSLinkPreviewView.class] ||
            ([subview isKindOfClass:OverView.class] && !((OverView *)subview).marksSelection)) {
            above = subview;
            break;
        }
    }
    NSUInteger index = self.superview == documentView ? [subviews indexOfObjectIdenticalTo:self] : NSNotFound;
    BOOL placed = index != NSNotFound;
    if (placed && above) placed = index < [subviews indexOfObjectIdenticalTo:above];
    if (placed && !above) placed = index == subviews.count - 1;
    for (NSUInteger i = index + 1; placed && i < subviews.count; i++) {
        NSView *later = subviews[i];
        if (later == above) break;
        if ([later isKindOfClass:OverView.class] && ((OverView *)later).marksSelection) placed = NO;
    }
    if (!placed) {
        if (self.superview != documentView) [self removeFromSuperview];
        [documentView addSubview:self positioned:above ? NSWindowBelow : NSWindowAbove relativeTo:above];
    }
    _subviewCount = documentView.subviews.count;
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    NSView *documentView = self.superview;
    if (!documentView) return;
    NSClipView *clip = documentView.enclosingScrollView.contentView;
    documentView.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followVisibleRect)
                                               name:NSViewFrameDidChangeNotification object:documentView];
    if (clip) {
        clip.postsBoundsChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followVisibleRect)
                                                   name:NSViewBoundsDidChangeNotification object:clip];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followVisibleRect)
                                                   name:NSViewFrameDidChangeNotification object:clip];
    }
    [self followVisibleRect];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

// The view covers the part of the document view in sight, drawn again as the pages move.
- (void)followVisibleRect
{
    NSView *documentView = self.superview;
    if (!documentView) return;
    if (documentView.subviews.count != _subviewCount) [self takePlaceInDocumentView];
    NSRect visible = NSIntersectionRect(documentView.visibleRect, documentView.bounds);
    if (NSIsEmptyRect(visible)) visible = documentView.visibleRect;
    if (!NSEqualRects(self.frame, visible)) self.frame = visible;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
    PDFView *view = self.pdfView;
    if (!view || !self.outlines || !view.document) return;
    BOOL dark = TSPageBoxDarkGround(view, TSPageBoxPaperOf(view));
    for (PDFPage *page in view.visiblePages) {
        NSRect shown = [self convertRect:[view convertRect:TSPageBoxEffectiveBounds(page, view.displayBox) fromPage:page] fromView:view];
        if (!NSIntersectsRect(NSInsetRect(shown, -2, -2), dirtyRect)) continue;
        TSPageBoxStrokeOutlines(view, page, self, self.outlines, dark, CGAffineTransformIdentity);
    }
}

@end

void TSPageBoxPrepareForPrinting(PDFDocument *document, PDFDisplayBox box)
{
    if (!document || box == kPDFDisplayBoxCropBox || document.isLocked) return;
    for (NSUInteger i = 0; i < document.pageCount; i++) {
        PDFPage *page = [document pageAtIndex:i];
        NSRect bounds = TSPageBoxEffectiveBounds(page, box);
        if (!NSIsEmptyRect(bounds)) [page setBounds:bounds forBox:kPDFDisplayBoxCropBox];
    }
}

#pragma mark - The document's choice

@implementation TSDocument (PreviewPageBox)

- (NSArray<MyPDFKitView *> *)previewPageBoxViews
{
    NSMutableArray<MyPDFKitView *> *views = [NSMutableArray array];
    for (id view in @[self.myPDFKitView ?: NSNull.null, self.myPDFKitView2 ?: NSNull.null])
        if ([view isKindOfClass:MyPDFKitView.class] && ![views containsObject:view]) [views addObject:view];
    return views;
}

- (void)changePreviewDisplayBox:(id)sender
{
    NSInteger tag = [sender tag];
    MyPDFKitView *view = (MyPDFKitView *)[self pdfKitView];
    if (!TSPageBoxTagIsValid(tag) || !view.document) return;
    PDFDisplayBox box = TSPageBoxForTag(tag);
    if (box == self.previewDisplayBox) return;
    self.previewDisplayBox = box;
    for (MyPDFKitView *part in [self previewPageBoxViews])
        [part changeDisplayBoxTo:box];
    [self updatePreviewLayoutControls];
}

- (void)togglePreviewBoxOutline:(id)sender
{
    NSInteger tag = [sender tag];
    MyPDFKitView *view = (MyPDFKitView *)[self pdfKitView];
    if (!TSPageBoxTagIsValid(tag) || !view.document) return;
    self.previewBoxOutlines ^= TSPageBoxOutlineBit(TSPageBoxForTag(tag));
    for (MyPDFKitView *part in [self previewPageBoxViews])
        [part updateBoxOutlines];
    [self updatePreviewLayoutControls];
}

- (void)showAllPreviewBoxOutlines:(id)sender
{
    (void)sender;
    MyPDFKitView *view = (MyPDFKitView *)[self pdfKitView];
    NSUInteger all = TSPageBoxAllOutlines();
    if (!view.document || self.previewBoxOutlines == all) return;
    self.previewBoxOutlines = all;
    for (MyPDFKitView *part in [self previewPageBoxViews])
        [part updateBoxOutlines];
    [self updatePreviewLayoutControls];
}

- (void)hideAllPreviewBoxOutlines:(id)sender
{
    (void)sender;
    if (!self.previewBoxOutlines) return;
    self.previewBoxOutlines = 0;
    for (MyPDFKitView *part in [self previewPageBoxViews])
        [part updateBoxOutlines];
    [self updatePreviewLayoutControls];
}

- (void)resetPreviewPageBox
{
    self.previewDisplayBox = kPDFDisplayBoxCropBox;
    self.previewBoxOutlines = 0;
    for (MyPDFKitView *part in [self previewPageBoxViews]) {
        part.displayBox = kPDFDisplayBoxCropBox;
        [part updateBoxOutlines];
        // A pinned popup is kept when the Preview shows the same PDF again (⌘1).
        [part showPinnedLinkPreviewsInDisplayBox];
    }
    [self updatePreviewLayoutControls];
}

- (BOOL)validatePreviewPageBoxItem:(NSMenuItem *)item
{
    MyPDFKitView *view = (MyPDFKitView *)[self pdfKitView];
    BOOL hasDocument = view.document != nil;
    if (item.action == @selector(changePreviewDisplayBox:)) {
        item.state = TSPageBoxTagIsValid(item.tag) && TSPageBoxForTag(item.tag) == self.previewDisplayBox
            ? NSControlStateValueOn : NSControlStateValueOff;
        return hasDocument && TSPageBoxTagIsValid(item.tag);
    }
    if (item.action == @selector(togglePreviewBoxOutline:)) {
        item.state = TSPageBoxTagIsValid(item.tag) && (self.previewBoxOutlines & TSPageBoxOutlineBit(TSPageBoxForTag(item.tag)))
            ? NSControlStateValueOn : NSControlStateValueOff;
        return hasDocument && TSPageBoxTagIsValid(item.tag);
    }
    if (item.action == @selector(showAllPreviewBoxOutlines:))
        return hasDocument && self.previewBoxOutlines != TSPageBoxAllOutlines();
    if (item.action == @selector(hideAllPreviewBoxOutlines:))
        return hasDocument && self.previewBoxOutlines != 0;
    return NO;
}

- (BOOL)isPreviewPageBoxAction:(SEL)action
{
    return action == @selector(changePreviewDisplayBox:) || action == @selector(togglePreviewBoxOutline:) ||
        action == @selector(showAllPreviewBoxOutlines:) || action == @selector(hideAllPreviewBoxOutlines:);
}

// The Page Box toolbar items of the document's windows show the choice in their tool tips.
- (void)updatePreviewPageBoxControls
{
    MyPDFKitView *view = (MyPDFKitView *)[self pdfKitView];
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    if (self.pdfKitWindow) [windows addObject:self.pdfKitWindow];
    if ([self fullSplitWindow]) [windows addObject:[self fullSplitWindow]];
    NSMutableArray<NSString *> *outlines = [NSMutableArray array];
    for (NSUInteger i = 0; i < 5; i++)
        if (self.previewBoxOutlines & TSPageBoxOutlineBit(TSPageBoxes[i])) [outlines addObject:TSPageBoxName(TSPageBoxes[i])];
    for (NSWindow *window in windows) {
        for (NSToolbarItem *item in window.toolbar.items) {
            if (![item.itemIdentifier isEqual:TSPreviewPageBoxToolbarID]) continue;
            item.enabled = view.document != nil;
            NSString *tip = [NSString stringWithFormat:@"%@: %@", item.label, TSPageBoxName(self.previewDisplayBox)];
            if (outlines.count) {
                NSString *heading = NSLocalizedStringFromTable(@"Box Outlines", @"ToolbarItems", @"");
                tip = [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@, %@: %@", @"ToolbarItems",
                    @"Tool tip of Page Box with outlines: the box shown, the heading Box Outlines, the boxes"),
                    tip, heading, [outlines componentsJoinedByString:@", "]];
            }
            item.toolTip = tip;
            NSMenu *menu = [(NSMenuToolbarItem *)item menu];
            for (NSMenuItem *choice in menu.itemArray)
                if ([self isPreviewPageBoxAction:choice.action]) choice.enabled = [self validatePreviewPageBoxItem:choice];
        }
    }
}

// The password of the PDF, while the document is open: never saved or logged.
static void *TSPageBoxPrintPasswordKey = &TSPageBoxPrintPasswordKey;

- (BOOL)unlockPrintDocument:(PDFDocument *)document showingPrintPanel:(BOOL)showsPanel
{
    if (!document.isLocked) return YES;
    NSString *kept = objc_getAssociatedObject(self, TSPageBoxPrintPasswordKey);
    if (kept && [document unlockWithPassword:kept]) return YES;
    NSWindow *window = self.windowForSheet;
    if (!window || window.attachedSheet) return NO;
    NSAlert *alert = [NSAlert new];
    alert.messageText = NSLocalizedString(@"Enter the password of this PDF to print it.", @"Sheet asking for the password of a locked PDF before printing");
    alert.informativeText = NSLocalizedString(@"It is the password you entered to show the PDF.", @"Under the sheet asking for the password of a locked PDF before printing");
    [alert addButtonWithTitle:NSLocalizedString(@"Print", @"Button of the sheet asking for the password of a locked PDF")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"Cancel")];
    NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 22)];
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;
    __weak TSDocument *weakSelf = self;
    NSURL *url = document.documentURL;
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        NSString *password = field.stringValue ?: @"";
        field.stringValue = @"";
        TSDocument *document = weakSelf;
        if (!document || !url || response != NSAlertFirstButtonReturn) return;
        // Printing opens the PDF again; a wrong password asks once more.
        PDFDocument *check = [[PDFDocument alloc] initWithURL:url];
        if ([check unlockWithPassword:password])
            objc_setAssociatedObject(document, TSPageBoxPrintPasswordKey, password, OBJC_ASSOCIATION_COPY_NONATOMIC);
        dispatch_async(dispatch_get_main_queue(), ^{ [document printShowingPrintPanel:showsPanel]; });
    }];
    return NO;
}

@end
