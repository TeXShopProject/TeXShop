#import "TSPreviewPageBox.h"
#import "MyPDFKitView.h"
#import "TSDocument.h"
#import "TSPreviewWindow.h"
#import "TSLinkPreviewView.h"
#import "OverView.h"
#import "TSPreviewAppearance.h"
#import "TSThemeSystemColor.h"
#import "TSPreviewSplitDivider.h"
#import <CoreText/CoreText.h>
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

NSString *TSPageBoxLetter(PDFDisplayBox box)
{
    switch (box) {
        case kPDFDisplayBoxMediaBox: return @"M";
        case kPDFDisplayBoxCropBox: return @"C";
        case kPDFDisplayBoxBleedBox: return @"B";
        case kPDFDisplayBoxTrimBox: return @"T";
        case kPDFDisplayBoxArtBox: return @"A";
    }
    return @"C";
}

NSString *TSPageBoxLettersOf(NSArray<NSNumber *> *boxes, NSUInteger written)
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSMutableArray<NSString *> *stoodIn = [NSMutableArray array];
    void (^close)(void) = ^{
        if (!stoodIn.count) return;
        [parts addObject:[NSString stringWithFormat:@"(%@)", [stoodIn componentsJoinedByString:@"·"]]];
        [stoodIn removeAllObjects];
    };
    for (NSNumber *number in boxes) {
        PDFDisplayBox box = (PDFDisplayBox)number.integerValue;
        BOOL isWritten = box == kPDFDisplayBoxMediaBox || (written & TSPageBoxOutlineBit(box));
        if (isWritten) {
            close();
            [parts addObject:TSPageBoxLetter(box)];
        } else [stoodIn addObject:TSPageBoxLetter(box)];
    }
    close();
    return [parts componentsJoinedByString:@"·"];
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
        // Crop marks: an L at each corner, outside the page, in line with its edges. Each mark ends
        // 3.95 from the edge of the page, so that the vertical ones end 0.55 from the top and bottom
        // of the icon and their round caps (0.45) stay inside it.
        CGFloat gap = 1.2, length = 2.75;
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

static const CGFloat TSPageBoxSwatchWidth = 16, TSPageBoxSwatchSecond = 14;

static NSFont *TSPageBoxArrowFont(void)
{
    return [NSFont systemFontOfSize:10 weight:NSFontWeightMedium];
}

static NSString *TSPageBoxArrowText(PDFDisplayBox source)
{
    return [@"←" stringByAppendingString:TSPageBoxLetter(source)];
}

// The width of the arrow and letter after the samples, with the room before them.
static CGFloat TSPageBoxArrowWidth(void)
{
    CGFloat width = 0;
    for (NSString *text in @[TSPageBoxArrowText(kPDFDisplayBoxMediaBox), TSPageBoxArrowText(kPDFDisplayBoxCropBox)])
        width = fmax(width, [text sizeWithAttributes:@{NSFontAttributeName: TSPageBoxArrowFont()}].width);
    return 2 + ceil(width);
}

// What the sample says to accessibility.
static NSString *TSPageBoxSwatchDescription(PDFDisplayBox box, TSPageBoxSwatchStyle style, PDFDisplayBox source, BOOL hasSource)
{
    NSString *name = TSPageBoxName(box), *from = TSPageBoxName(source);
    if (box == kPDFDisplayBoxMediaBox) return name;
    switch (style) {
        case TSPageBoxSwatchUnknown:
            return [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@, not known yet whether written in the PDF", @"ToolbarItems",
                @"Spoken for the sample of a box outline in Page Box while the PDF is not read: the box"), name];
        case TSPageBoxSwatchSolid:
            return [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@, written in the PDF", @"ToolbarItems",
                @"Spoken for the sample of a box outline in Page Box: the box"), name];
        case TSPageBoxSwatchDotted:
            if (hasSource) return [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@, not written in the PDF, drawn at the %@", @"ToolbarItems",
                @"Spoken for the dotted sample of a box outline in Page Box: the box, the box at whose place it is drawn"), name, from];
            return [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@, not written in the PDF", @"ToolbarItems",
                @"Spoken for the dotted sample of a box outline in Page Box: the box"), name];
        case TSPageBoxSwatchBoth:
            if (hasSource) return [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@, written in the PDF on some pages, drawn at the %@ on the others", @"ToolbarItems",
                @"Spoken for the solid and dotted samples of a box outline in Page Box: the box, the box at whose place it is drawn"), name, from];
            return [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@, written in the PDF on some pages", @"ToolbarItems",
                @"Spoken for the solid and dotted samples of a box outline in Page Box: the box"), name];
    }
    return name;
}

NSImage *TSPageBoxStyledSwatch(PDFDisplayBox box, BOOL darkGround, TSPageBoxSwatchStyle style,
                               PDFDisplayBox source, BOOL hasSource, CGFloat width)
{
    static NSMutableDictionary<NSString *, NSImage *> *swatches;
    if (!swatches) swatches = [NSMutableDictionary dictionary];
    if (box == kPDFDisplayBoxMediaBox) style = TSPageBoxSwatchSolid;
    BOOL arrow = hasSource && (style == TSPageBoxSwatchDotted || style == TSPageBoxSwatchBoth);
    width = fmax(width, TSPageBoxSwatchWidth + (style == TSPageBoxSwatchBoth ? TSPageBoxSwatchSecond : 0) +
                        (arrow ? TSPageBoxArrowWidth() : 0));
    NSString *key = [NSString stringWithFormat:@"%ld %d %ld %ld %d %g", (long)box, darkGround && box == kPDFDisplayBoxCropBox,
                     (long)style, (long)source, arrow, width];
    NSImage *swatch = swatches[key];
    if (swatch) return swatch;
    NSColor *color = TSPageBoxOutlineColor(box, darkGround);
    swatch = [NSImage imageWithSize:NSMakeSize(width, 12) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        void (^sample)(CGFloat, BOOL) = ^(CGFloat x, BOOL solid) {
            NSBezierPath *outline = [NSBezierPath bezierPathWithRect:NSInsetRect(NSMakeRect(x, 0, TSPageBoxSwatchWidth, NSHeight(rect)), 1.75, 1.75)];
            outline.lineWidth = 1.5;
            if (!solid) {
                CGFloat dash[2] = { 1.5, 1.5 };
                [outline setLineDash:dash count:2 phase:0];
            }
            [color setStroke];
            [outline stroke];
        };
        CGFloat x = 0;
        if (style == TSPageBoxSwatchBoth) {
            sample(x, YES);
            x += TSPageBoxSwatchSecond;
            sample(x, NO);
        } else sample(x, style != TSPageBoxSwatchDotted);
        x += TSPageBoxSwatchWidth;
        if (arrow) {
            NSDictionary *attributes = @{NSFontAttributeName: TSPageBoxArrowFont(), NSForegroundColorAttributeName: NSColor.secondaryLabelColor};
            NSString *text = TSPageBoxArrowText(source);
            NSSize size = [text sizeWithAttributes:attributes];
            [text drawAtPoint:NSMakePoint(x + 2, (NSHeight(rect) - size.height) / 2) withAttributes:attributes];
        }
        return YES;
    }];
    swatch.accessibilityDescription = TSPageBoxSwatchDescription(box, style, source, hasSource);
    swatches[key] = swatch;
    return swatch;
}

NSImage *TSPageBoxSwatch(PDFDisplayBox box, BOOL darkGround)
{
    return TSPageBoxStyledSwatch(box, darkGround, TSPageBoxSwatchUnknown, kPDFDisplayBoxMediaBox, NO, 0);
}

TSPageBoxSwatchStyle TSPageBoxStyleOnPages(PDFDisplayBox box, NSArray<PDFPage *> *pages, PDFDisplayBox *source, BOOL *hasSource)
{
    *source = kPDFDisplayBoxMediaBox;
    *hasSource = NO;
    if (box == kPDFDisplayBoxMediaBox) return TSPageBoxSwatchSolid;
    if (!pages.count) return TSPageBoxSwatchUnknown;
    BOOL anyWritten = NO, anyNot = NO, sameSource = YES;
    PDFDisplayBox found = kPDFDisplayBoxMediaBox;
    for (PDFPage *page in pages) {
        BOOL read = NO;
        NSUInteger written = TSPageBoxWrittenBoxesRead(page, &read);
        if (!read) return TSPageBoxSwatchUnknown;
        if (written & TSPageBoxOutlineBit(box)) {
            anyWritten = YES;
            continue;
        }
        // PDFKit stands in the CropBox for BleedBox, TrimBox and ArtBox, the MediaBox for the CropBox.
        PDFDisplayBox from = box != kPDFDisplayBoxCropBox && (written & TSPageBoxOutlineBit(kPDFDisplayBoxCropBox))
            ? kPDFDisplayBoxCropBox : kPDFDisplayBoxMediaBox;
        if (anyNot && from != found) sameSource = NO;
        found = from;
        anyNot = YES;
    }
    if (anyNot && sameSource) {
        *source = found;
        *hasSource = YES;
    }
    if (anyWritten && anyNot) return TSPageBoxSwatchBoth;
    return anyNot ? TSPageBoxSwatchDotted : TSPageBoxSwatchSolid;
}

// A row of an outline in Page Box: accessibility reads, after its name, what its sample shows. AppKit
// gives a menu row to accessibility by its title alone and leaves out the label set on it.
@interface TSPageBoxOutlineMenuItem : NSMenuItem
@end

@implementation TSPageBoxOutlineMenuItem

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
- (NSArray<NSAccessibilityAttributeName> *)accessibilityAttributeNames
{
    NSArray<NSAccessibilityAttributeName> *names = [super accessibilityAttributeNames];
    return [names containsObject:NSAccessibilityDescriptionAttribute] ? names : [names arrayByAddingObject:NSAccessibilityDescriptionAttribute];
}

- (nullable id)accessibilityAttributeValue:(NSAccessibilityAttributeName)attribute
{
    if ([attribute isEqualToString:NSAccessibilityDescriptionAttribute]) {
        NSString *said = self.image.accessibilityDescription;
        return said.length && ![said isEqualToString:self.title] ? said : nil;
    }
    return [super accessibilityAttributeValue:attribute];
}
#pragma clang diagnostic pop

@end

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

void TSPageBoxUpdateSwatches(NSMenu *menu, BOOL darkGround, NSArray<PDFPage *> *pages)
{
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray)
        if (item.action == NSSelectorFromString(@"togglePreviewBoxOutline:") && TSPageBoxTagIsValid(item.tag)) [items addObject:item];
    // One width for all the samples, so that the names stay in line.
    TSPageBoxSwatchStyle styles[5];
    PDFDisplayBox sources[5];
    BOOL hasSources[5];
    CGFloat width = TSPageBoxSwatchWidth;
    BOOL anyBoth = NO, anyArrow = NO;
    for (NSUInteger i = 0; i < items.count && i < 5; i++) {
        styles[i] = TSPageBoxStyleOnPages(TSPageBoxForTag(items[i].tag), pages, &sources[i], &hasSources[i]);
        if (styles[i] == TSPageBoxSwatchBoth) anyBoth = YES;
        if (hasSources[i] && (styles[i] == TSPageBoxSwatchDotted || styles[i] == TSPageBoxSwatchBoth)) anyArrow = YES;
    }
    if (anyBoth) width += TSPageBoxSwatchSecond;
    if (anyArrow) width += TSPageBoxArrowWidth();
    for (NSUInteger i = 0; i < items.count && i < 5; i++) {
        NSMenuItem *item = items[i];
        NSImage *swatch = TSPageBoxStyledSwatch(TSPageBoxForTag(item.tag), darkGround, styles[i], sources[i], hasSources[i], width);
        if (item.image != swatch) item.image = swatch;
        // The row says what the sample shows. Only a plain row changes its class: it has no state of its own.
        if (object_getClass(item) == NSMenuItem.class) object_setClass(item, TSPageBoxOutlineMenuItem.class);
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
    NSArray<PDFPage *> *pages = nil;
    if ([document isKindOfClass:TSDocument.class]) {
        // The part of the Preview in use, and the pages it shows.
        MyPDFKitView *view = (MyPDFKitView *)[document pdfKitView];
        if (view) {
            dark = TSPageBoxDarkGround(view, view.previewPaperColor);
            if (view.document) pages = view.visiblePages;
        }
    }
    TSPageBoxUpdateSwatches(menu, dark, pages);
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
    TSPageBoxUpdateSwatches(menu, NO, nil);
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
    TSPageBoxUpdateSwatches(menu, NO, nil);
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

#pragma mark - The boxes a page writes

static CGPDFDictionaryRef TSPageBoxDictionaryOfPage(PDFPage *page)
{
    CGPDFPageRef ref = page.pageRef;
    return ref ? CGPDFPageGetDictionary(ref) : NULL;
}

CGPDFDictionaryRef (*TSPageBoxPageDictionary)(PDFPage *page) = TSPageBoxDictionaryOfPage;

// Four finite numbers, as a box is written; anything else makes PDFKit stand in for the box.
static BOOL TSPageBoxIsWrittenIn(CGPDFDictionaryRef dictionary, const char *key)
{
    CGPDFArrayRef array = NULL;
    if (!dictionary || !CGPDFDictionaryGetArray(dictionary, key, &array) || !array) return NO;
    if (CGPDFArrayGetCount(array) != 4) return NO;
    for (size_t i = 0; i < 4; i++) {
        CGPDFReal value = 0;
        if (!CGPDFArrayGetNumber(array, i, &value) || !isfinite(value)) return NO;
    }
    return YES;
}

static void *TSPageBoxWrittenKey = &TSPageBoxWrittenKey;

NSUInteger TSPageBoxWrittenBoxesRead(PDFPage *page, BOOL *read)
{
    NSUInteger written = TSPageBoxOutlineBit(kPDFDisplayBoxMediaBox);
    if (read) *read = NO;
    if (!page) return written;
    NSNumber *kept = objc_getAssociatedObject(page, TSPageBoxWrittenKey);
    if (kept) {
        if (read) *read = YES;
        return kept.unsignedIntegerValue;
    }
    CGPDFDictionaryRef dictionary = TSPageBoxPageDictionary(page);
    // Not kept: the next drawing asks again.
    if (!dictionary) return written;
    if (read) *read = YES;
    if (TSPageBoxIsWrittenIn(dictionary, "BleedBox")) written |= TSPageBoxOutlineBit(kPDFDisplayBoxBleedBox);
    if (TSPageBoxIsWrittenIn(dictionary, "TrimBox")) written |= TSPageBoxOutlineBit(kPDFDisplayBoxTrimBox);
    if (TSPageBoxIsWrittenIn(dictionary, "ArtBox")) written |= TSPageBoxOutlineBit(kPDFDisplayBoxArtBox);
    // A CropBox is inherited from the Pages nodes above; one that is not four numbers is passed over.
    NSMutableSet<NSValue *> *seen = [NSMutableSet set];
    CGPDFDictionaryRef node = dictionary;
    for (NSUInteger depth = 0; node && depth < 64; depth++) {
        NSValue *key = [NSValue valueWithPointer:node];
        if ([seen containsObject:key]) break;
        [seen addObject:key];
        if (TSPageBoxIsWrittenIn(node, "CropBox")) {
            written |= TSPageBoxOutlineBit(kPDFDisplayBoxCropBox);
            break;
        }
        CGPDFDictionaryRef parent = NULL;
        node = CGPDFDictionaryGetDictionary(node, "Parent", &parent) ? parent : NULL;
    }
    objc_setAssociatedObject(page, TSPageBoxWrittenKey, @(written), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return written;
}

NSUInteger TSPageBoxWrittenBoxes(PDFPage *page)
{
    return TSPageBoxWrittenBoxesRead(page, NULL);
}

#pragma mark - Laying out the outlines and letters of a page

// One outline: its line, inside the box, in the coordinates drawn in.
@interface TSPageBoxStroke : NSObject
@property PDFDisplayBox box;
@property CGRect line;
@property BOOL solid;
@end
@implementation TSPageBoxStroke
@end

// The letters of the boxes at one place.
@interface TSPageBoxMark : NSObject
@property PDFDisplayBox firstBox;
@property (strong) NSMutableArray<NSNumber *> *boxes;
@property (copy) NSString *text;
@property CGRect outline;
@property CGRect line;
// Where the letters are drawn (their glyphs), and whether that is above the box shown, on the ground.
@property CGRect glyphs;
@property BOOL above;
@property BOOL placed;
@end
@implementation TSPageBoxMark
@end

@interface TSPageBoxLayout : NSObject
@property CGRect shown;
@property CGFloat point;
@property BOOL flipped;
@property (strong) NSMutableArray<TSPageBoxStroke *> *strokes;
@property (strong) NSMutableArray<TSPageBoxMark *> *marks;
// The parts of the lines left out under the letters on them.
@property (strong) NSMutableArray<NSValue *> *cuts;
@end
@implementation TSPageBoxLayout
@end

static NSFont *TSPageBoxMarkFont(CGFloat point)
{
    return [NSFont systemFontOfSize:9 * point weight:NSFontWeightMedium];
}

static CTLineRef TSPageBoxCreateLine(NSString *text, CGFloat point, CGColorRef _Nullable color)
{
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    attributes[(id)kCTFontAttributeName] = TSPageBoxMarkFont(point);
    if (color) attributes[(id)kCTForegroundColorAttributeName] = (__bridge id)color;
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:attributes];
    return CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
}

// The glyphs of the letters, from their baseline origin, y upward.
static CGRect TSPageBoxGlyphBounds(NSString *text, CGFloat point)
{
    CTLineRef line = TSPageBoxCreateLine(text, point, NULL);
    CGRect bounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CFRelease(line);
    return bounds;
}

static const CGFloat TSPageBoxSlack = 0.01;

static BOOL TSPageBoxWithin(CGRect inner, CGRect outer)
{
    return CGRectContainsRect(CGRectInset(outer, -TSPageBoxSlack, -TSPageBoxSlack), inner);
}

// Whether rect goes above the top of area on screen.
static BOOL TSPageBoxAboveTop(CGRect rect, CGRect area, BOOL flipped)
{
    return flipped ? CGRectGetMinY(rect) < CGRectGetMinY(area) - TSPageBoxSlack
                   : CGRectGetMaxY(rect) > CGRectGetMaxY(area) + TSPageBoxSlack;
}

// The rectangles to try for letters at base among others: base, then moved right past those in the
// way, then moved left past them.
static NSArray<NSValue *> *TSPageBoxCandidates(CGRect base, NSArray<NSValue *> *others, CGFloat point)
{
    BOOL (^blocked)(CGRect, CGRect *) = ^BOOL(CGRect rect, CGRect *by) {
        for (NSValue *value in others) {
            CGRect other = value.rectValue;
            if (CGRectIntersectsRect(CGRectInset(rect, -point, 0), other)) {
                if (by) *by = other;
                return YES;
            }
        }
        return NO;
    };
    CGRect other = CGRectZero;
    if (!blocked(base, &other)) return @[[NSValue valueWithRect:base]];
    NSMutableArray<NSValue *> *candidates = [NSMutableArray array];
    CGRect right = base;
    for (NSUInteger i = 0; i <= others.count && blocked(right, &other); i++)
        right.origin.x = CGRectGetMaxX(other) + point;
    if (!blocked(right, NULL)) [candidates addObject:[NSValue valueWithRect:right]];
    CGRect left = base;
    for (NSUInteger i = 0; i <= others.count && blocked(left, &other); i++)
        left.origin.x = CGRectGetMinX(other) - point - CGRectGetWidth(left);
    if (!blocked(left, NULL)) [candidates addObject:[NSValue valueWithRect:left]];
    return candidates;
}

// Places the letters of mark: on the middle of the part of the top edge in sight; above the box shown
// when they would go above region there and there is room (sight, clear of the boxes shown in
// obstacles); otherwise moved down inside. Not placed when they do not fit.
static void TSPageBoxPlaceMark(TSPageBoxLayout *layout, TSPageBoxMark *mark, CGRect region, CGRect sight,
                               NSArray<NSValue *> *obstacles, NSMutableArray<NSValue *> *onLines,
                               NSMutableArray<NSValue *> *aboveBox)
{
    CGFloat point = layout.point;
    BOOL flipped = layout.flipped;
    CGRect line = mark.line, shown = layout.shown;
    CGFloat top = flipped ? CGRectGetMinY(line) : CGRectGetMaxY(line);
    // The top edge must be in sight.
    if (top < CGRectGetMinY(region) - TSPageBoxSlack || top > CGRectGetMaxY(region) + TSPageBoxSlack) return;
    CGFloat low = fmax(CGRectGetMinX(line), CGRectGetMinX(region));
    CGFloat high = fmin(CGRectGetMaxX(line), CGRectGetMaxX(region));
    CGRect glyphs = TSPageBoxGlyphBounds(mark.text, point);
    CGFloat width = CGRectGetWidth(glyphs), height = CGRectGetHeight(glyphs);
    if (!(width > 0) || high - low < width + 4 * point) return;
    BOOL (^alongEdge)(CGRect) = ^BOOL(CGRect rect) {
        return CGRectGetMinX(rect) >= low + 2 * point - TSPageBoxSlack && CGRectGetMaxX(rect) <= high - 2 * point + TSPageBoxSlack;
    };
    CGFloat middle = (low + high) / 2;
    CGRect onLine = CGRectMake(middle - width / 2, top - height / 2, width, height);
    if (TSPageBoxAboveTop(onLine, region, flipped)) {
        CGRect above = onLine;
        above.origin.y = flipped ? CGRectGetMinY(shown) - point - height : CGRectGetMaxY(shown) + point;
        for (NSValue *value in TSPageBoxCandidates(above, aboveBox, point)) {
            CGRect rect = value.rectValue, room = CGRectInset(rect, -point, -point);
            if (!alongEdge(rect) || !TSPageBoxWithin(room, sight)) continue;
            BOOL clear = YES;
            for (NSValue *obstacle in obstacles)
                if (CGRectIntersectsRect(room, obstacle.rectValue)) { clear = NO; break; }
            if (!clear) continue;
            mark.glyphs = rect;
            mark.above = YES;
            mark.placed = YES;
            [aboveBox addObject:[NSValue valueWithRect:rect]];
            return;
        }
        // Inside instead, its top at the top of the region.
        if (flipped) onLine.origin.y = CGRectGetMinY(region);
        else onLine.origin.y = CGRectGetMaxY(region) - height;
    }
    for (NSValue *value in TSPageBoxCandidates(onLine, onLines, point)) {
        CGRect rect = value.rectValue;
        if (!alongEdge(rect) || !TSPageBoxWithin(rect, region)) continue;
        mark.glyphs = rect;
        mark.placed = YES;
        [onLines addObject:[NSValue valueWithRect:rect]];
        // The lines are left out under the letters and 2 points on each side of them.
        CGRect cut = CGRectUnion(rect, CGRectMake(CGRectGetMinX(rect), top - point, width, 2 * point));
        [layout.cuts addObject:[NSValue valueWithRect:CGRectInset(cut, -2 * point, 0)]];
        return;
    }
}

// The outlines and letters of the page as target draws them. region: where letters may lie on the
// lines; sight: where letters above the box shown may lie, with a point around them; obstacles: the
// boxes shown of the pages near, which those letters keep clear of.
static TSPageBoxLayout *_Nullable TSPageBoxLayoutPage(PDFView *view, PDFPage *page, NSView *target, CGContextRef cg,
    NSUInteger mask, CGAffineTransform magnify, CGRect lens, CGRect sight, NSArray<NSValue *> *obstacles)
{
    if (!mask || !page || !target || !cg) return nil;
    CGRect (^place)(NSRect) = ^CGRect(NSRect bounds) {
        NSRect inTarget = [target convertRect:[view convertRect:bounds fromPage:page] fromView:view];
        return CGRectApplyAffineTransform(NSRectToCGRect(inTarget), magnify);
    };
    // One point on screen, in the coordinates drawn in.
    CGFloat point = fabs([target convertSize:NSMakeSize(1, 1) fromView:nil].width);
    if (!(point > 0) || !isfinite(point)) return nil;
    CGRect shown = TSPageBoxOnPixels(cg, place(TSPageBoxEffectiveBounds(page, view.displayBox)));
    if (CGRectIsEmpty(shown)) return nil;
    TSPageBoxLayout *layout = [TSPageBoxLayout new];
    layout.shown = shown;
    layout.point = point;
    layout.flipped = target.isFlipped;
    layout.strokes = [NSMutableArray array];
    layout.marks = [NSMutableArray array];
    layout.cuts = [NSMutableArray array];
    // The MediaBox alone needs no look at the page dictionary.
    NSUInteger written = mask == TSPageBoxOutlineBit(kPDFDisplayBoxMediaBox) ? mask : TSPageBoxWrittenBoxes(page);
    NSRect media = [page boundsForBox:kPDFDisplayBoxMediaBox];
    // Later boxes lie over earlier ones.
    for (NSUInteger i = 0; i < 5; i++) {
        PDFDisplayBox box = TSPageBoxes[i];
        BOOL isWritten = (written & TSPageBoxOutlineBit(box)) != 0;
        if (!(mask & TSPageBoxOutlineBit(box))) continue;
        // A box off the MediaBox has nothing to draw.
        if (box != kPDFDisplayBoxMediaBox && NSIsEmptyRect(NSIntersectionRect([page boundsForBox:box], media))) continue;
        CGRect outline = TSPageBoxOnPixels(cg, place(TSPageBoxEffectiveBounds(page, box)));
        // The line lies inside the box, so that one at the edge of the box shown is seen.
        CGRect line = CGRectInset(outline, point / 2, point / 2);
        if (CGRectIsEmpty(line) || CGRectGetWidth(line) <= 0 || CGRectGetHeight(line) <= 0) continue;
        TSPageBoxStroke *stroke = [TSPageBoxStroke new];
        stroke.box = box;
        stroke.line = line;
        stroke.solid = isWritten;
        [layout.strokes addObject:stroke];
        // Boxes at the same place, on the pixels drawn in, share their letters.
        TSPageBoxMark *same = nil;
        for (TSPageBoxMark *mark in layout.marks)
            if (CGRectEqualToRect(mark.outline, outline)) { same = mark; break; }
        if (same) {
            [same.boxes addObject:@(box)];
            continue;
        }
        TSPageBoxMark *mark = [TSPageBoxMark new];
        mark.firstBox = box;
        mark.boxes = [NSMutableArray arrayWithObject:@(box)];
        mark.outline = outline;
        mark.line = line;
        [layout.marks addObject:mark];
    }
    // The letters are settled before they are measured, cut out and drawn.
    for (TSPageBoxMark *mark in layout.marks) mark.text = TSPageBoxLettersOf(mark.boxes, written);
    CGRect region = CGRectIsNull(lens) ? shown : CGRectIntersection(shown, lens);
    if (!CGRectIsNull(lens)) sight = CGRectIntersection(sight, lens);
    NSMutableArray<NSValue *> *onLines = [NSMutableArray array], *aboveBox = [NSMutableArray array];
    NSArray<NSValue *> *clear = [obstacles arrayByAddingObject:[NSValue valueWithRect:shown]];
    if (!CGRectIsEmpty(region))
        for (TSPageBoxMark *mark in layout.marks)
            TSPageBoxPlaceMark(layout, mark, region, sight, clear, onLines, aboveBox);
    return layout;
}

static void TSPageBoxDrawMark(CGContextRef cg, TSPageBoxLayout *layout, TSPageBoxMark *mark, BOOL darkGround)
{
    CGColorRef color = TSPageBoxOutlineColor(mark.firstBox, darkGround).CGColor;
    CTLineRef line = TSPageBoxCreateLine(mark.text, layout.point, color);
    CGRect bounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGRect glyphs = mark.glyphs;
    CGContextSaveGState(cg);
    CGFloat x = CGRectGetMinX(glyphs) - CGRectGetMinX(bounds), y;
    // Upright on screen, whatever the turn of the page.
    if (layout.flipped) {
        CGContextSetTextMatrix(cg, CGAffineTransformMakeScale(1, -1));
        y = CGRectGetMinY(glyphs) + CGRectGetMaxY(bounds);
    } else {
        CGContextSetTextMatrix(cg, CGAffineTransformIdentity);
        y = CGRectGetMinY(glyphs) - CGRectGetMinY(bounds);
    }
    CGContextSetTextPosition(cg, x, y);
    CTLineDraw(line, cg);
    CGContextRestoreGState(cg);
    CFRelease(line);
}

// The outlines, and the letters on them, cut to the box shown.
static void TSPageBoxDrawLayout(CGContextRef cg, TSPageBoxLayout *layout, BOOL darkGround)
{
    CGFloat point = layout.point;
    CGRect shown = layout.shown;
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, shown);
    CGContextSaveGState(cg);
    for (NSValue *cut in layout.cuts) TSPageBoxClipOutRect(cg, cut.rectValue);
    CGContextSetShouldAntialias(cg, true);
    CGContextSetLineWidth(cg, point);
    CGContextSetLineJoin(cg, kCGLineJoinMiter);
    CGContextSetLineCap(cg, kCGLineCapButt);
    for (TSPageBoxStroke *stroke in layout.strokes) {
        CGContextSetStrokeColorWithColor(cg, TSPageBoxOutlineColor(stroke.box, darkGround).CGColor);
        CGRect line = stroke.line;
        if (stroke.solid) {
            CGContextSetLineDash(cg, 0, NULL, 0);
            CGContextStrokeRect(cg, line);
            continue;
        }
        // A point drawn, two left; from the top left corner on screen, clockwise, for every box alike.
        CGFloat dash[2] = { point, 2 * point };
        CGContextSetLineDash(cg, 0, dash, 2);
        CGFloat top = layout.flipped ? CGRectGetMinY(line) : CGRectGetMaxY(line);
        CGFloat bottom = layout.flipped ? CGRectGetMaxY(line) : CGRectGetMinY(line);
        CGContextBeginPath(cg);
        CGContextMoveToPoint(cg, CGRectGetMinX(line), top);
        CGContextAddLineToPoint(cg, CGRectGetMaxX(line), top);
        CGContextAddLineToPoint(cg, CGRectGetMaxX(line), bottom);
        CGContextAddLineToPoint(cg, CGRectGetMinX(line), bottom);
        CGContextClosePath(cg);
        CGContextStrokePath(cg);
    }
    CGContextRestoreGState(cg);
    for (TSPageBoxMark *mark in layout.marks)
        if (mark.placed && !mark.above) TSPageBoxDrawMark(cg, layout, mark, darkGround);
    CGContextRestoreGState(cg);
}

// Whether the ground around the pages is dark, as it is seen (the gutter of TSApplyPreviewInversion).
static BOOL TSPageBoxGroundAroundIsDark(PDFView *view)
{
    if (![view conformsToProtocol:@protocol(TSSplitDividerColors)]) return NO;
    NSArray<NSColor *> *colors = [(id<TSSplitDividerColors>)view splitDividerBackgroundColors];
    if (colors.count < 2) return NO;
    CGFloat luminance = TSThemeLuminance(colors[1]);
    return luminance >= 0 && luminance < 0.5;
}

// Where letters above the pages may lie, in target's coordinates: what the clip view shows.
static CGRect TSPageBoxSight(PDFView *view, NSView *target)
{
    NSClipView *clip = view.documentView.enclosingScrollView.contentView;
    if (!clip) return CGRectNull;
    return NSRectToCGRect([target convertRect:clip.bounds fromView:clip]);
}

void TSPageBoxStrokeOutlines(PDFView *view, PDFPage *page, NSView *target, NSUInteger mask, BOOL darkGround,
                             CGAffineTransform magnify, NSRect lens)
{
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    if (!context) return;
    CGContextRef cg = context.CGContext;
    // The lens shows this page alone, on its paper. Letters above it lie in the lens, where the
    // view shows it (a lens may reach past the edge of the view).
    CGRect sight = NSRectToCGRect(lens), clip = TSPageBoxSight(view, target);
    if (!CGRectIsNull(clip)) sight = CGRectIntersection(sight, clip);
    TSPageBoxLayout *layout = TSPageBoxLayoutPage(view, page, target, cg, mask, magnify,
                                                  NSRectToCGRect(lens), sight, @[]);
    if (!layout) return;
    TSPageBoxDrawLayout(cg, layout, darkGround);
    for (TSPageBoxMark *mark in layout.marks)
        if (mark.placed && mark.above) TSPageBoxDrawMark(cg, layout, mark, darkGround);
}

// The pages near those in sight: the boxes shown of their neighbours keep the letters above clear, and
// a page just below the view may have its letters in sight.
static NSArray<PDFPage *> *TSPageBoxPagesNear(PDFView *view)
{
    PDFDocument *document = view.document;
    NSArray<PDFPage *> *visible = view.visiblePages;
    if (!document || !visible.count) return @[];
    // One page or one spread at a time: PDFKit places the pages not shown where the shown ones are.
    if (view.displayMode == kPDFDisplaySinglePage || view.displayMode == kPDFDisplayTwoUp) return visible;
    NSInteger first = NSIntegerMax, last = -1;
    for (PDFPage *page in visible) {
        NSInteger index = (NSInteger)[document indexForPage:page];
        if (index < 0 || index == NSNotFound) continue;
        first = MIN(first, index);
        last = MAX(last, index);
    }
    if (last < 0) return visible;
    NSMutableArray<PDFPage *> *pages = [NSMutableArray array];
    NSInteger count = (NSInteger)document.pageCount;
    for (NSInteger i = MAX(0, first - 2); i <= MIN(count - 1, last + 2); i++) {
        PDFPage *page = [document pageAtIndex:(NSUInteger)i];
        if (page) [pages addObject:page];
    }
    return pages;
}

static NSArray<NSValue *> *TSPageBoxShownOf(PDFView *view, NSArray<PDFPage *> *pages, NSView *target, CGContextRef cg)
{
    NSMutableArray<NSValue *> *shown = [NSMutableArray array];
    for (PDFPage *page in pages) {
        NSRect rect = [target convertRect:[view convertRect:TSPageBoxEffectiveBounds(page, view.displayBox) fromPage:page] fromView:view];
        [shown addObject:[NSValue valueWithRect:NSRectFromCGRect(TSPageBoxOnPixels(cg, NSRectToCGRect(rect)))]];
    }
    return shown;
}

@interface TSPageBoxOutlineView () <TSPreviewInvertsItself>
@end

@interface TSPageBoxLabelView ()
- (void)takePlaceInClipView;
@end

@implementation TSPageBoxOutlineView {
    NSUInteger _subviewCount;
}

static void *TSPageBoxOutlineViewKey = &TSPageBoxOutlineViewKey;
static void *TSPageBoxLabelViewKey = &TSPageBoxLabelViewKey;

+ (TSPageBoxOutlineView *)outlineViewOfView:(PDFView *)view
{
    TSPageBoxOutlineView *outline = objc_getAssociatedObject(view, TSPageBoxOutlineViewKey);
    return outline.outlines ? outline : nil;
}

+ (void)showOutlines:(NSUInteger)mask inView:(PDFView *)view
{
    TSPageBoxOutlineView *outline = objc_getAssociatedObject(view, TSPageBoxOutlineViewKey);
    TSPageBoxLabelView *labels = objc_getAssociatedObject(view, TSPageBoxLabelViewKey);
    if (!mask || !view.documentView) {
        outline.outlines = 0;
        labels.outlines = 0;
        [outline removeFromSuperview];
        [labels removeFromSuperview];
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
    // The letters above the pages.
    if (!labels) {
        labels = [[TSPageBoxLabelView alloc] initWithFrame:NSZeroRect];
        labels.pdfView = view;
        objc_setAssociatedObject(view, TSPageBoxLabelViewKey, labels, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    labels.outlines = mask;
    [labels takePlaceInClipView];
    labels.needsDisplay = YES;
}

+ (void)redrawInView:(PDFView *)view
{
    [[self outlineViewOfView:view] setNeedsDisplay:YES];
    [[TSPageBoxLabelView labelViewOfView:view] setNeedsDisplay:YES];
}

+ (void)hideInView:(PDFView *)view during:(void (NS_NOESCAPE ^)(void))block
{
    TSPageBoxOutlineView *outline = objc_getAssociatedObject(view, TSPageBoxOutlineViewKey);
    TSPageBoxLabelView *labels = objc_getAssociatedObject(view, TSPageBoxLabelViewKey);
    BOOL hidden = outline.hidden, labelsHidden = labels.hidden;
    outline.hidden = YES;
    labels.hidden = YES;
    @try {
        block();
    } @finally {
        outline.hidden = hidden;
        labels.hidden = labelsHidden;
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
    CGContextRef cg = NSGraphicsContext.currentContext.CGContext;
    if (!view || !self.outlines || !view.document || !cg) return;
    BOOL dark = TSPageBoxDarkGround(view, TSPageBoxPaperOf(view));
    NSArray<PDFPage *> *near = TSPageBoxPagesNear(view);
    NSArray<NSValue *> *obstacles = TSPageBoxShownOf(view, near, self, cg);
    CGRect sight = TSPageBoxSight(view, self);
    for (PDFPage *page in view.visiblePages) {
        NSRect shown = [self convertRect:[view convertRect:TSPageBoxEffectiveBounds(page, view.displayBox) fromPage:page] fromView:view];
        if (!NSIntersectsRect(NSInsetRect(shown, -2, -2), dirtyRect)) continue;
        TSPageBoxLayout *layout = TSPageBoxLayoutPage(view, page, self, cg, self.outlines,
                                                      CGAffineTransformIdentity, CGRectNull, sight, obstacles);
        if (layout) TSPageBoxDrawLayout(cg, layout, dark);
    }
}

@end

@implementation TSPageBoxLabelView

+ (TSPageBoxLabelView *)labelViewOfView:(PDFView *)view
{
    TSPageBoxLabelView *labels = objc_getAssociatedObject(view, TSPageBoxLabelViewKey);
    return labels.superview ? labels : nil;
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

// In the current clip view, just above the current document view.
- (void)takePlaceInClipView
{
    NSView *documentView = self.pdfView.documentView;
    NSClipView *clip = documentView.enclosingScrollView.contentView;
    if (!documentView || !clip || documentView.superview != clip) {
        [self removeFromSuperview];
        return;
    }
    NSArray<NSView *> *subviews = clip.subviews;
    NSUInteger index = self.superview == clip ? [subviews indexOfObjectIdenticalTo:self] : NSNotFound;
    NSUInteger below = [subviews indexOfObjectIdenticalTo:documentView];
    if (index == NSNotFound || below == NSNotFound || index != below + 1) {
        if (self.superview) [self removeFromSuperview];
        [clip addSubview:self positioned:NSWindowAbove relativeTo:documentView];
    }
    [self followClip];
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    NSView *clip = self.superview;
    if (!clip) return;
    clip.postsBoundsChangedNotifications = YES;
    clip.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followClip)
                                               name:NSViewBoundsDidChangeNotification object:clip];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followClip)
                                               name:NSViewFrameDidChangeNotification object:clip];
    // Link popups lie in the document view: their places are left out of the letters.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(linkPreviewMoved:)
                                               name:TSLinkPreviewViewPlaceDidChangeNotification object:nil];
    NSView *documentView = self.pdfView.documentView;
    if (documentView) {
        documentView.postsFrameChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followClip)
                                                   name:NSViewFrameDidChangeNotification object:documentView];
    }
    [self followClip];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)linkPreviewMoved:(NSNotification *)note
{
    NSView *container = [note.object isKindOfClass:NSView.class] ? note.object : nil;
    PDFView *view = self.pdfView;
    if (container && view && [container isDescendantOf:view]) self.needsDisplay = YES;
}

// The view covers what the clip view shows, drawn again as the pages move.
- (void)followClip
{
    NSView *clip = self.superview;
    if (!clip) return;
    NSView *documentView = self.pdfView.documentView;
    // A new document view (another PDF) comes in under the view; it goes back above it.
    if (documentView && documentView.superview == clip) {
        NSArray<NSView *> *subviews = clip.subviews;
        NSUInteger index = [subviews indexOfObjectIdenticalTo:self], below = [subviews indexOfObjectIdenticalTo:documentView];
        if (index != NSNotFound && below != NSNotFound && index != below + 1) {
            [self takePlaceInClipView];
            return;
        }
    }
    if (!NSEqualRects(self.frame, clip.bounds)) self.frame = clip.bounds;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
    PDFView *view = self.pdfView;
    CGContextRef cg = NSGraphicsContext.currentContext.CGContext;
    if (!view || !view.document || !cg || !self.outlines) return;
    NSArray<PDFPage *> *near = TSPageBoxPagesNear(view);
    if (!near.count) return;
    NSArray<NSValue *> *obstacles = TSPageBoxShownOf(view, near, self, cg);
    CGRect sight = TSPageBoxSight(view, self);
    BOOL dark = TSPageBoxGroundAroundIsDark(view);
    CGContextSaveGState(cg);
    // Link popups and the magnifying glass lie over the letters.
    NSView *documentView = view.documentView;
    CGFloat pixel = fabs([self convertSize:NSMakeSize(1, 1) fromView:nil].width) / MAX(1.0, self.window.backingScaleFactor);
    for (NSView *sibling in documentView.subviews) {
        if (sibling.isHiddenOrHasHiddenAncestor) continue;
        if ([sibling isKindOfClass:TSLinkPreviewView.class]) {
            CGRect frame = CGRectInset(NSRectToCGRect([self convertRect:sibling.bounds fromView:sibling]), -pixel, -pixel);
            CGFloat radius = fmin([TSLinkPreviewView cornerRadius] + pixel, fmin(CGRectGetWidth(frame), CGRectGetHeight(frame)) / 2);
            CGPathRef shape = CGPathCreateWithRoundedRect(frame, radius, radius, NULL);
            TSPageBoxClipOut(cg, shape);
            CGPathRelease(shape);
        } else if ([sibling isKindOfClass:OverView.class] && !((OverView *)sibling).marksSelection) {
            // The lens with its frame, drawn inside it.
            NSRect lens = ((OverView *)sibling).lensRect;
            if (!NSIsEmptyRect(lens)) TSPageBoxClipOutRect(cg, NSRectToCGRect([self convertRect:lens fromView:sibling]));
        }
    }
    for (PDFPage *page in near) {
        TSPageBoxLayout *layout = TSPageBoxLayoutPage(view, page, self, cg, self.outlines,
                                                      CGAffineTransformIdentity, CGRectNull, sight, obstacles);
        for (TSPageBoxMark *mark in layout.marks) {
            if (!mark.placed || !mark.above || !CGRectIntersectsRect(mark.glyphs, NSRectToCGRect(dirtyRect))) continue;
            TSPageBoxDrawMark(cg, layout, mark, dark);
        }
    }
    CGContextRestoreGState(cg);
}

@end

void TSPageBoxLabelsNeedDisplay(NSView *view)
{
    for (NSView *above = view; above; above = above.superview) {
        if (![above isKindOfClass:PDFView.class]) continue;
        [[TSPageBoxLabelView labelViewOfView:(PDFView *)above] setNeedsDisplay:YES];
        return;
    }
}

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
