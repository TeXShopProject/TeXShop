//
//  TSSpreadCombineUI.m
//  TeXShop
//

#import "TSSpreadCombineUI.h"
#import "TSPageBoxGeometry.h"

static NSString *const TSSpreadCombineRotationItem = @"TSShortcut.rotateCounterclockwise:.0";

NSInteger TSSpreadCombineKindOfAction(SEL action)
{
    if (action == @selector(combineSpreadSideBySide:)) return TSSpreadCombineKindSpreadSideBySide;
    if (action == @selector(combineSpreadTopToBottom:)) return TSSpreadCombineKindSpreadTopToBottom;
    if (action == @selector(combineAllSpreadsSideBySide:)) return TSSpreadCombineKindAllSideBySide;
    if (action == @selector(combineAllSpreadsTopToBottom:)) return TSSpreadCombineKindAllTopToBottom;
    return -1;
}

SEL TSSpreadCombineActionOfKind(TSSpreadCombineKind kind)
{
    switch (kind) {
        case TSSpreadCombineKindSpreadSideBySide: return @selector(combineSpreadSideBySide:);
        case TSSpreadCombineKindSpreadTopToBottom: return @selector(combineSpreadTopToBottom:);
        case TSSpreadCombineKindAllSideBySide: return @selector(combineAllSpreadsSideBySide:);
        case TSSpreadCombineKindAllTopToBottom: return @selector(combineAllSpreadsTopToBottom:);
    }
    return @selector(combineSpreadSideBySide:);
}

static NSString *TSSpreadCombineTitle(TSSpreadCombineKind kind)
{
    switch (kind) {
        case TSSpreadCombineKindSpreadSideBySide: return NSLocalizedString(@"Combine Spread Side by Side", @"Combine Spreads item");
        case TSSpreadCombineKindSpreadTopToBottom: return NSLocalizedString(@"Combine Spread Top to Bottom", @"Combine Spreads item");
        case TSSpreadCombineKindAllSideBySide: return NSLocalizedString(@"Combine All Spreads Side by Side", @"Combine Spreads item");
        case TSSpreadCombineKindAllTopToBottom: return NSLocalizedString(@"Combine All Spreads Top to Bottom", @"Combine Spreads item");
    }
    return @"";
}

NSArray<NSString *> *TSSpreadCombineIconNumbers(BOOL sideBySide, BOOL rightToLeft, BOOL cover)
{
    // A spread as the Page Layout menu draws it: [2|3] after a cover, [1|2] without, turned for right to left.
    NSArray<NSString *> *pair = cover ? @[@"2", @"3"] : @[@"1", @"2"];
    if (sideBySide && rightToLeft)
        return @[pair[1], pair[0]];
    return pair;
}

// Drawn as the symbols of the menus are: 16 points high for one spread, the two lines above it for all.
static NSImage *TSSpreadCombineDrawnImage(TSSpreadCombineKind kind, BOOL rightToLeft, BOOL cover, BOOL numbers, NSString *label)
{
    BOOL sideBySide = kind == TSSpreadCombineKindSpreadSideBySide || kind == TSSpreadCombineKindAllSideBySide;
    BOOL all = kind == TSSpreadCombineKindAllSideBySide || kind == TSSpreadCombineKindAllTopToBottom;
    const CGFloat line = 1.25;
    NSSize spread = sideBySide ? NSMakeSize(19, 13) : NSMakeSize(11, 17);
    CGFloat rise = all ? 4.5 : 0;
    // One width for all four, so that the titles of the items line up.
    NSSize size = NSMakeSize(20, spread.height + 1 + rise);
    NSImage *image = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.blackColor set];
        NSRect whole = NSMakeRect(floor((size.width - spread.width) / 2) + 0.5, 0.5, spread.width, spread.height);
        NSRect first, second;
        if (sideBySide)
            NSDivideRect(whole, &first, &second, spread.width / 2, NSMinXEdge);
        else
            NSDivideRect(whole, &first, &second, spread.height / 2, NSMaxYEdge);
        for (NSValue *value in @[[NSValue valueWithRect:first], [NSValue valueWithRect:second]]) {
            NSBezierPath *page = [NSBezierPath bezierPathWithRect:NSInsetRect(value.rectValue, line / 2, line / 2)];
            page.lineWidth = line;
            [page stroke];
        }
        // The numbers of the pages, left to right or top to bottom.
        NSArray<NSString *> *numbersShown = TSSpreadCombineIconNumbers(sideBySide, rightToLeft, cover);
        NSFont *font = [NSFont monospacedDigitSystemFontOfSize:sideBySide ? 8.5 : 7 weight:NSFontWeightSemibold];
        NSDictionary *attributes = @{NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.blackColor};
        NSArray<NSValue *> *places = @[[NSValue valueWithRect:first], [NSValue valueWithRect:second]];
        for (NSUInteger i = 0; numbers && i < 2; i++) {
            NSString *number = numbersShown[i];
            NSSize text = [number sizeWithAttributes:attributes];
            NSRect place = places[i].rectValue;
            [number drawAtPoint:NSMakePoint(NSMidX(place) - text.width / 2, NSMidY(place) - text.height / 2 + 0.25) withAttributes:attributes];
        }
        // The lines of the items for all pages.
        if (all) {
            CGFloat y = NSMaxY(whole) + 1.5;
            for (NSNumber *inset in @[@0.12, @0.26]) {
                NSBezierPath *path = [NSBezierPath bezierPath];
                path.lineWidth = 1.1;
                path.lineCapStyle = NSLineCapStyleRound;
                [path moveToPoint:NSMakePoint(NSMinX(whole) + spread.width * inset.doubleValue, y)];
                [path lineToPoint:NSMakePoint(NSMaxX(whole) - spread.width * inset.doubleValue, y)];
                [path stroke];
                y += 2.2;
            }
        }
        return YES;
    }];
    image.template = YES;
    image.accessibilityDescription = label;
    return image;
}

NSImage *TSSpreadCombineImage(TSSpreadCombineKind kind, BOOL rightToLeft, BOOL cover, NSString *label)
{
    return TSSpreadCombineDrawnImage(kind, rightToLeft, cover, YES, label);
}

NSMenuToolbarItem *TSSpreadCombineToolbarItem(id target)
{
    NSString *label = NSLocalizedStringFromTable(@"Combine Spreads", @"ToolbarItems", @"Toolbar item of the Preview with the Combine Spreads items");
    NSMenuToolbarItem *item = [[NSMenuToolbarItem alloc] initWithItemIdentifier:TSSpreadCombineToolbarID];
    item.label = label;
    item.paletteLabel = label;
    item.toolTip = label;
    // The pages without their numbers: the same for either order.
    item.image = TSSpreadCombineDrawnImage(TSSpreadCombineKindAllSideBySide, NO, NO, NO, label);
    item.showsIndicator = YES;
    item.visibilityPriority = NSToolbarItemVisibilityPriorityUser;
    // The items act on the document of the window, also while the window is behind others.
    NSMenu *menu = TSSpreadCombineSubmenu();
    for (NSMenuItem *entry in menu.itemArray)
        if (!entry.isSeparatorItem) {
            entry.target = target;
            entry.tag = TSSpreadCombineToolbarTag;
            // The shortcuts belong to the items of the menu bar.
            entry.identifier = nil;
        }
    item.menu = menu;
    return item;
}

void TSSpreadCombineUpdateItemImage(NSMenuItem *item, NSInteger kind, BOOL rightToLeft, BOOL cover)
{
    if (kind < 0)
        return;
    if (@available(macOS 26.0, *)) {
        NSNumber *order = @((rightToLeft ? 1 : 0) | (cover ? 2 : 0));
        // Drawn again only when the order or the cover changes.
        if (item.image && [item.representedObject isEqual:order])
            return;
        item.representedObject = order;
        item.image = TSSpreadCombineImage((TSSpreadCombineKind)kind, rightToLeft, cover, item.title);
        if (@available(macOS 27.0, *))
            item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
    }
}

NSMenu *TSSpreadCombineSubmenu(void)
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Open Combined Spreads", @"Combine Spreads submenu")];
    for (NSInteger kind = 0; kind < 4; kind++) {
        if (kind == 2)
            [menu addItem:[NSMenuItem separatorItem]];
        SEL action = TSSpreadCombineActionOfKind(kind);
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:TSSpreadCombineTitle(kind) action:action keyEquivalent:@""];
        item.identifier = [NSString stringWithFormat:@"TSShortcut.%@.0", NSStringFromSelector(action)];
        TSSpreadCombineUpdateItemImage(item, kind, NO, NO);
        [menu addItem:item];
    }
    return menu;
}

static NSMenuItem *TSSpreadCombineFindItem(NSMenu *menu, NSString *identifier)
{
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.identifier isEqualToString:identifier])
            return item;
        NSMenuItem *found = item.submenu ? TSSpreadCombineFindItem(item.submenu, identifier) : nil;
        if (found)
            return found;
    }
    return nil;
}

void TSInstallSpreadCombineMenu(NSMenu *mainMenu)
{
    NSMenuItem *rotation = mainMenu ? TSSpreadCombineFindItem(mainMenu, TSSpreadCombineRotationItem) : nil;
    NSMenu *menu = rotation.menu;
    if (menu == nil || TSSpreadCombineFindItem(menu, @"TSShortcut.combineSpreadSideBySide:.0"))
        return;
    NSInteger index = [menu indexOfItem:rotation] + 1;
    NSMenuItem *open = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open Combined Spreads", @"Combine Spreads submenu") action:nil keyEquivalent:@""];
    open.identifier = @"TSSpreadCombineMenu";
    open.submenu = TSSpreadCombineSubmenu();
    [menu insertItem:[NSMenuItem separatorItem] atIndex:index];
    [menu insertItem:open atIndex:index + 1];
}

BOOL TSSpreadCombineReadPages(PDFDocument *model, PDFDisplayBox box, NSURL *input, TSSpreadCombinePage *pages)
{
    CGPDFDocumentRef file = CGPDFDocumentCreateWithURL((__bridge CFURLRef)input);
    if (file == NULL)
        return NO;
    NSUInteger count = model.pageCount;
    BOOL good = (NSUInteger)CGPDFDocumentGetNumberOfPages(file) == count && !CGPDFDocumentIsEncrypted(file);
    for (NSUInteger i = 0; good && i < count; i++) {
        PDFPage *page = [model pageAtIndex:i];
        CGPDFPageRef filePage = CGPDFDocumentGetPage(file, i + 1);
        if (page == nil || filePage == NULL) {
            good = NO;
            break;
        }
        CGRect media = CGPDFPageGetBoxRect(filePage, kCGPDFMediaBox);
        NSRect shownMedia = [page boundsForBox:kPDFDisplayBoxMediaBox];
        NSInteger fileTurn = ((CGPDFPageGetRotationAngle(filePage) % 360) + 360) % 360;
        NSInteger shownTurn = ((page.rotation % 360) + 360) % 360;
        // The written PDF has the pages of the model: the same MediaBox, turned as they are seen.
        good = fabs(CGRectGetMinX(media) - NSMinX(shownMedia)) <= 0.01 && fabs(CGRectGetMinY(media) - NSMinY(shownMedia)) <= 0.01 &&
            fabs(CGRectGetWidth(media) - NSWidth(shownMedia)) <= 0.01 && fabs(CGRectGetHeight(media) - NSHeight(shownMedia)) <= 0.01 &&
            fileTurn == shownTurn;
        pages[i].mediaBox = media;
        pages[i].fileTurn = fileTurn;
        pages[i].shownBox = TSPageBoxEffectiveBounds(page, box);
        pages[i].shownTurn = shownTurn;
    }
    CGPDFDocumentRelease(file);
    return good;
}
