// SPDX-License-Identifier: GPL-2.0-or-later
// The small marks of the two search options that matter most, "Aa" (match case) and ".*" (regular expression): in the
// menus of recent searches and in the rules of a multiple replacement set. An option that is on is framed in the
// accent color; one that is off is faint and has no frame.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The mark of the case option.
static NSString *const TSSearchOptionBadgeMatchCase = @"Aa";
/// The mark of the regular expression option.
static NSString *const TSSearchOptionBadgeRegularExpression = @".*";
/// The size of a mark.
static const CGFloat TSSearchOptionBadgeWidth = 24, TSSearchOptionBadgeHeight = 16;

static inline NSFont *TSSearchOptionBadgeFont(void)
{
    return [NSFont systemFontOfSize:NSFont.smallSystemFontSize - 1 weight:NSFontWeightSemibold];
}

/// Draws `title` centered in `rect` in `color`, framed when `on`.
static inline void TSDrawSearchOptionBadgeInColor(NSString *title, BOOL on, NSRect rect, NSColor *color, CGFloat fillAlpha)
{
    if (on) {
        NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0.5, 0.5) xRadius:4 yRadius:4];
        [[color colorWithAlphaComponent:fillAlpha] setFill];
        [frame fill];
        [color setStroke];
        frame.lineWidth = 1;
        [frame stroke];
    }
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = NSTextAlignmentCenter;
    NSDictionary<NSAttributedStringKey, id> *attributes = @{NSFontAttributeName: TSSearchOptionBadgeFont(),
                                                           NSForegroundColorAttributeName: color,
                                                           NSParagraphStyleAttributeName: style};
    NSSize size = [title sizeWithAttributes:attributes];
    [title drawInRect:NSMakeRect(NSMinX(rect), NSMidY(rect) - size.height / 2, NSWidth(rect), size.height) withAttributes:attributes];
}

/// Draws `title` centered in `rect` as a menu item shows it, framed when `on`. `highlighted` is for a highlighted
/// menu item, whose text has its own color.
static inline void TSDrawSearchOptionBadge(NSString *title, BOOL on, NSRect rect, BOOL highlighted)
{
    NSColor *color;
    if (on)
        color = highlighted ? NSColor.selectedMenuItemTextColor : NSColor.controlAccentColor;
    else
        color = highlighted ? [NSColor.selectedMenuItemTextColor colorWithAlphaComponent:0.5] : NSColor.tertiaryLabelColor;
    TSDrawSearchOptionBadgeInColor(title, on, rect, color, highlighted ? 0.22 : 0.14);
}

NS_ASSUME_NONNULL_END
