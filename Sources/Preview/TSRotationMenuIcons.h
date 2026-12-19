//
//  TSRotationMenuIcons.h
//  TeXShop
//
//  Icons of the four rotation items of the Preview menu, which form one group of the menu.
//  The items for the page shown use the symbols rotate.right and rotate.left; those for all
//  pages add the two lines of square.stack above the square, the arrow raised over them.
//

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Measured on rotate.right and rotate.left at 400 points (442 by 501, from the top):
// the square spans 97 to 390 (rotate.left: 50 to 343) and 173 to 465, its lines 31 wide.
static inline NSImage * _Nullable TSRotationMenuImage(BOOL allPages, BOOL counterclockwise, NSString *label)
{
    NSImage *symbol = [NSImage imageWithSystemSymbolName:counterclockwise ? @"rotate.left" : @"rotate.right"
                                accessibilityDescription:label];
    if (symbol == nil || !allPages)
        return symbol;
    NSSize size = symbol.size;
    CGFloat k = size.width / 442.0;
    // The lines of square.stack, their gaps and their insets, in proportion to its square.
    CGFloat line = 27.0 * k, gap1 = 28.0 * k, gap2 = 24.0 * k;
    CGFloat rise = gap1 + line + gap2 + line;
    // The arrowhead keeps 23 from the square: the square is taken with a narrow border,
    // and a wide one keeps the square of the raised symbol away from the arrow.
    CGFloat side = 293.0 * k, narrow = 15.0 * k, wide = 30.0 * k;
    NSRect square = NSMakeRect((counterclockwise ? 50.0 : 97.0) * k, (501.0 - 465.0) * k, side, side);
    NSImage *image = [NSImage imageWithSize:NSMakeSize(size.width, size.height + rise) flipped:NO
                             drawingHandler:^BOOL(NSRect rect) {
        NSRect symbolRect = NSMakeRect(0, 0, size.width, size.height);
        // The square, where the symbol has it.
        [NSGraphicsContext saveGraphicsState];
        [[NSBezierPath bezierPathWithRect:NSInsetRect(square, -narrow, -narrow)] addClip];
        [symbol drawInRect:symbolRect];
        [NSGraphicsContext restoreGraphicsState];
        // The arrow, raised above the lines.
        [NSGraphicsContext saveGraphicsState];
        NSBezierPath *clip = [NSBezierPath bezierPathWithRect:rect];
        [clip appendBezierPath:[NSBezierPath bezierPathWithRect:NSInsetRect(NSOffsetRect(square, 0, rise), -wide, -wide)]];
        clip.windingRule = NSWindingRuleEvenOdd;
        [clip addClip];
        [symbol drawInRect:NSOffsetRect(symbolRect, 0, rise)];
        [NSGraphicsContext restoreGraphicsState];
        // The two lines.
        [NSColor.blackColor set];
        CGFloat y = NSMaxY(square) + gap1 + line / 2;
        for (NSNumber *inset in @[@0.12, @0.28]) {
            NSBezierPath *path = [NSBezierPath bezierPath];
            path.lineWidth = line;
            path.lineCapStyle = NSLineCapStyleRound;
            [path moveToPoint:NSMakePoint(NSMinX(square) + side * inset.doubleValue + line / 2, y)];
            [path lineToPoint:NSMakePoint(NSMaxX(square) - side * inset.doubleValue - line / 2, y)];
            [path stroke];
            y += line + gap2;
        }
        return YES;
    }];
    image.template = YES;
    image.accessibilityDescription = label;
    return image;
}

static inline NSMenuItem * _Nullable TSMenuItemWithIdentifier(NSMenu *menu, NSString *identifier)
{
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.identifier isEqualToString:identifier])
            return item;
        if (item.submenu) {
            NSMenuItem *found = TSMenuItemWithIdentifier(item.submenu, identifier);
            if (found)
                return found;
        }
    }
    return nil;
}

// macOS 26 is the first system whose menus show icons; the menus of earlier systems stay as they were.
// macOS 27 hides the images of menu items unless they ask to be shown, as Preview of macOS does for its rotation items.
static inline void TSInstallRotationMenuIcons(NSMenu * _Nullable mainMenu)
{
    if (@available(macOS 26.0, *)) {
        if (mainMenu == nil)
            return;
        NSArray<NSString *> *identifiers = @[@"TSShortcut.rotatePageClockwise:.0", @"TSShortcut.rotatePageCounterclockwise:.0",
                                             @"TSShortcut.rotateClockwise:.0", @"TSShortcut.rotateCounterclockwise:.0"];
        [identifiers enumerateObjectsUsingBlock:^(NSString *identifier, NSUInteger index, BOOL *stop) {
            NSMenuItem *item = TSMenuItemWithIdentifier(mainMenu, identifier);
            if (item == nil)
                return;
            item.image = TSRotationMenuImage(index >= 2, index % 2 == 1, item.title);
            if (@available(macOS 27.0, *))
                item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
        }];
    }
}

NS_ASSUME_NONNULL_END
