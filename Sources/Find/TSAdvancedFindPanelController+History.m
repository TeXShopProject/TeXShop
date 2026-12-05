// SPDX-License-Identifier: GPL-2.0-or-later
// The recent searches and replacement strings of the Advanced Find panel, in the menus of the fields' icons.
#import <objc/runtime.h>
#import "TSAdvancedFindPanelController+Private.h"
#import "TSAdvancedFindOptionsForm.h"

/// A string on one line of a menu: each line break (LF, CR or CRLF, and the Unicode line and paragraph separators)
/// is shown as ⏎.
static NSString *TSHistoryLine(NSString *string)
{
    NSMutableString *line = [string mutableCopy];
    for (NSString *lineBreak in @[@"\r\n", @"\r", @"\n", @"\u2028", @"\u2029"]) // CRLF first: one ⏎, not two
        [line replaceOccurrencesOfString:lineBreak withString:@"⏎" options:NSLiteralSearch range:NSMakeRange(0, line.length)];
    return line;
}

/// What a recent search keeps beyond its strings and the two options its icons show: the other options of both
/// kinds of search, a section a line, and the syntax of a replacement, for the tooltip and VoiceOver.
static NSArray<NSString *> *TSOtherConditions(TSAdvancedFindRecentSearch *search)
{
    return [TSAdvancedFindOptionsForm descriptionsOfOptions:search.options replacementSyntax:search.replacementSyntax
                                                showsSyntax:search.isReplacement];
}

/// One recent search in the find field's menu: the find string, under it the replacement string of a replacement,
/// and at the right the case and regular expression options, framed when they are on.
@interface TSRecentSearchMenuItemView : NSView
@property (nonatomic, readonly) TSAdvancedFindRecentSearch *search;
/// The menu highlights this item (set by the menu's delegate, before the menu draws it).
@property (nonatomic) BOOL selected;
@property (nonatomic, readonly) NSVisualEffectView *selection;
@property (nonatomic, readonly) NSView *content;
- (void)drawContent;
@end

/// Draws the item over its highlight.
@interface TSRecentSearchMenuItemContent : NSView
@end

@implementation TSRecentSearchMenuItemContent
- (void)drawRect:(NSRect)dirtyRect { [(TSRecentSearchMenuItemView *)self.superview drawContent]; }
- (nullable NSView *)hitTest:(NSPoint)point { return nil; } // the clicks go to the item
@end

@implementation TSRecentSearchMenuItemView

static const CGFloat TSRecentLeft = 14, TSRecentRight = 10, TSBadgeWidth = 24, TSBadgeHeight = 16, TSBadgeGap = 4, TSTextGap = 10;

+ (NSFont *)findFont { return [NSFont monospacedSystemFontOfSize:NSFont.systemFontSize - 1 weight:NSFontWeightRegular]; }
+ (NSFont *)replaceFont { return [NSFont monospacedSystemFontOfSize:NSFont.smallSystemFontSize - 1 weight:NSFontWeightRegular]; }
+ (NSFont *)badgeFont { return [NSFont systemFontOfSize:NSFont.smallSystemFontSize - 1 weight:NSFontWeightSemibold]; }

+ (NSString *)replacementLine:(TSAdvancedFindRecentSearch *)search
{
    NSString *_Nullable replaceString = search.replaceString;
    NSString *replace = TSLocalized(@"AdvancedFind.RecentSearch.Empty", @"(empty)");
    if (replaceString != nil && replaceString.length > 0)
        replace = TSHistoryLine(replaceString);
    return [@"→ " stringByAppendingString:replace];
}

- (instancetype)initWithSearch:(TSAdvancedFindRecentSearch *)search width:(CGFloat)width
{
    CGFloat height = search.isReplacement ? 36 : 22;
    if ((self = [super initWithFrame:NSMakeRect(0, 0, width, height)])) {
        _search = search;
        self.autoresizingMask = NSViewWidthSizable;
        // The highlight of a menu item, as the menu draws it for its own items.
        _selection = [[NSVisualEffectView alloc] initWithFrame:NSInsetRect(self.bounds, 5, 0)];
        _selection.material = NSVisualEffectMaterialSelection;
        _selection.state = NSVisualEffectStateActive;
        _selection.emphasized = YES;
        _selection.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _selection.wantsLayer = YES;
        _selection.layer.cornerRadius = 4;
        _selection.layer.masksToBounds = YES;
        _selection.hidden = YES;
        [self addSubview:_selection];
        _content = [[TSRecentSearchMenuItemContent alloc] initWithFrame:self.bounds];
        _content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_content];
        NSMutableArray<NSString *> *tip = [NSMutableArray arrayWithObject:search.findString];
        NSString *_Nullable replaceString = search.replaceString;
        if (replaceString != nil) {
            NSString *shown = replaceString.length > 0 ? replaceString : TSLocalized(@"AdvancedFind.RecentSearch.Empty", @"(empty)");
            [tip addObject:[@"→ " stringByAppendingString:shown]];
        }
        [tip addObjectsFromArray:TSOtherConditions(search)];
        self.toolTip = [tip componentsJoinedByString:@"\n"];
    }
    return self;
}

- (BOOL)matchesCase { return (self.search.options & TSRegexFindIgnoreCase) == 0; }
- (BOOL)usesRegularExpression { return (self.search.options & TSRegexFindRegularExpression) != 0; }

- (void)setSelected:(BOOL)selected
{
    if (_selected == selected)
        return;
    _selected = selected;
    self.selection.hidden = !selected;
    self.content.needsDisplay = YES;
}

/// Return or Enter (on the keypad), with or without modifier keys.
static BOOL TSIsChooseKey(NSEvent *event)
{
    NSString *_Nullable characters = event.charactersIgnoringModifiers;
    if (characters == nil || characters.length != 1)
        return NO;
    unichar character = [characters characterAtIndex:0];
    return character == NSCarriageReturnCharacter || character == NSEnterCharacter;
}

/// A menu does not choose an item with a view when Return is pressed. While the item is highlighted, the menu makes
/// it the first responder and gives it the keys, so it chooses itself on Return and Enter and passes the other keys
/// on, where the menu jumps to the item the typed letters begin. When it is not highlighted it takes no keys: the
/// menu then opens with nothing highlighted, as before.
- (BOOL)acceptsFirstResponder { return self.selected; }

- (void)keyDown:(NSEvent *)event
{
    if (!TSIsChooseKey(event)) {
        [super keyDown:event];
        return;
    }
    if (self.selected)
        [self chooseItem];
}

/// The whole item takes the clicks, not its highlight or its drawing.
- (nullable NSView *)hitTest:(NSPoint)point
{
    return NSPointInRect([self convertPoint:point fromView:self.superview], self.bounds) ? self : nil;
}

- (void)drawBadge:(NSString *)title on:(BOOL)on inRect:(NSRect)rect highlighted:(BOOL)highlighted
{
    NSColor *color;
    if (on) {
        // On: framed, in the accent color, or in the color of a highlighted item's text.
        color = highlighted ? NSColor.selectedMenuItemTextColor : NSColor.controlAccentColor;
        NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0.5, 0.5) xRadius:4 yRadius:4];
        [[color colorWithAlphaComponent:highlighted ? 0.22 : 0.14] setFill];
        [frame fill];
        [color setStroke];
        frame.lineWidth = 1;
        [frame stroke];
    } else {
        // Off: no frame, faint.
        color = highlighted ? [NSColor.selectedMenuItemTextColor colorWithAlphaComponent:0.5] : NSColor.tertiaryLabelColor;
    }
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = NSTextAlignmentCenter;
    NSDictionary *attributes = @{NSFontAttributeName: [self.class badgeFont], NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style};
    NSSize size = [title sizeWithAttributes:attributes];
    [title drawInRect:NSMakeRect(NSMinX(rect), NSMidY(rect) - size.height / 2, NSWidth(rect), size.height) withAttributes:attributes];
}

- (void)drawContent
{
    BOOL highlighted = self.selected;
    NSRect bounds = self.content.bounds;
    CGFloat badgesLeft = NSMaxX(bounds) - TSRecentRight - 2 * TSBadgeWidth - TSBadgeGap;
    NSRect regex = NSMakeRect(NSMaxX(bounds) - TSRecentRight - TSBadgeWidth, NSMidY(bounds) - TSBadgeHeight / 2, TSBadgeWidth, TSBadgeHeight);
    NSRect matchCase = NSOffsetRect(regex, -(TSBadgeWidth + TSBadgeGap), 0);
    [self drawBadge:@"Aa" on:self.matchesCase inRect:NSIntegralRect(matchCase) highlighted:highlighted];
    [self drawBadge:@".*" on:self.usesRegularExpression inRect:NSIntegralRect(regex) highlighted:highlighted];

    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    CGFloat textWidth = MAX(0, badgesLeft - TSTextGap - TSRecentLeft);
    NSColor *primary = highlighted ? NSColor.selectedMenuItemTextColor : NSColor.labelColor;
    NSColor *secondary = highlighted ? [NSColor.selectedMenuItemTextColor colorWithAlphaComponent:0.8] : NSColor.secondaryLabelColor;
    NSDictionary *findAttributes = @{NSFontAttributeName: [self.class findFont], NSForegroundColorAttributeName: primary, NSParagraphStyleAttributeName: style};
    NSString *find = TSHistoryLine(self.search.findString);
    CGFloat findHeight = ceil([find sizeWithAttributes:findAttributes].height);
    NSStringDrawingOptions options = NSStringDrawingTruncatesLastVisibleLine | NSStringDrawingUsesLineFragmentOrigin;
    if (!self.search.isReplacement) {
        [find drawWithRect:NSMakeRect(TSRecentLeft, floor(NSMidY(bounds) - findHeight / 2), textWidth, findHeight) options:options attributes:findAttributes context:nil];
        return;
    }
    NSDictionary *replaceAttributes = @{NSFontAttributeName: [self.class replaceFont], NSForegroundColorAttributeName: secondary, NSParagraphStyleAttributeName: style};
    NSString *replace = [self.class replacementLine:self.search];
    CGFloat replaceHeight = ceil([replace sizeWithAttributes:replaceAttributes].height);
    CGFloat top = floor(NSMidY(bounds) - (findHeight + replaceHeight) / 2);
    // Flipped or not, the find string is the upper line.
    NSRect findRect = NSMakeRect(TSRecentLeft, self.content.isFlipped ? top : top + replaceHeight, textWidth, findHeight);
    NSRect replaceRect = NSMakeRect(TSRecentLeft, self.content.isFlipped ? top + findHeight : top, textWidth, replaceHeight);
    [find drawWithRect:findRect options:options attributes:findAttributes context:nil];
    [replace drawWithRect:replaceRect options:options attributes:replaceAttributes context:nil];
}

/// Chooses the item as the menu does for its own items: one action, and the menu closes.
- (BOOL)chooseItem
{
    NSMenuItem *item = self.enclosingMenuItem;
    NSMenu *menu = item.menu;
    NSInteger index = item ? [menu indexOfItem:item] : -1;
    if (!menu || index < 0 || !item.isEnabled)
        return NO;
    [menu cancelTracking];
    [menu performActionForItemAtIndex:index];
    return YES;
}

/// A click, or a release after dragging into the menu with the button held, chooses the item.
- (void)mouseUp:(NSEvent *)event
{
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds))
        [self chooseItem];
}

#pragma mark Accessibility

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityMenuItemRole; }

- (NSString *)accessibilityLabel
{
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:self.search.findString];
    if (self.search.isReplacement)
        [parts addObject:[self.class replacementLine:self.search]];
    if (self.matchesCase)
        [parts addObject:TSLocalized(@"AdvancedFind.RecentSearch.MatchCase", @"Match case")];
    if (self.usesRegularExpression)
        [parts addObject:TSLocalized(@"AdvancedFind.RegularExpression", @"Regular expression")];
    return [parts componentsJoinedByString:@", "];
}

- (nullable NSString *)accessibilityHelp
{
    NSArray<NSString *> *others = TSOtherConditions(self.search);
    return others.count > 0 ? [others componentsJoinedByString:@"\n"] : nil;
}

- (NSArray *)accessibilityChildren { return @[]; }
- (BOOL)accessibilityPerformPress { return [self chooseItem]; }

@end

/// The target and the delegate of a history menu, kept by the menu: it acts on the settings the menu was made for
/// (the panel's, or those of the window of the TeX sources of a root), and shows the highlight of the recent searches.
@interface TSHistoryMenuHandler : NSObject <NSMenuDelegate>
@property (nonatomic, strong) TSAdvancedFindSettings *settings;
@property (nonatomic, weak) TSAdvancedFindPanelController *panel;
@end

static const void *TSHistoryMenuHandlerKey = &TSHistoryMenuHandlerKey;

@implementation TSHistoryMenuHandler

- (void)menu:(NSMenu *)menu willHighlightItem:(nullable NSMenuItem *)highlighted
{
    for (NSMenuItem *item in menu.itemArray)
        if ([item.view isKindOfClass:[TSRecentSearchMenuItemView class]])
            ((TSRecentSearchMenuItemView *)item.view).selected = item == highlighted;
}

- (void)menuDidClose:(NSMenu *)menu
{
    [self menu:menu willHighlightItem:nil];
}

/// Puts a recent search back: the find string, the replacement string (empty for a search) and the options. Nothing
/// is replaced and Find All does not run; the order of the recent searches stays.
- (void)chooseRecentSearch:(NSMenuItem *)sender
{
    TSAdvancedFindRecentSearch *search = sender.representedObject;
    if (![search isKindOfClass:[TSAdvancedFindRecentSearch class]])
        return;
    [self.settings restoreRecentSearch:search];
    [self.panel reloadFromSettings];
}

/// A recent replacement string goes into the replacement field only.
- (void)chooseHistory:(NSMenuItem *)sender
{
    NSString *string = sender.representedObject;
    if (![string isKindOfClass:[NSString class]])
        return;
    self.settings.replaceString = string;
    [self.panel reloadFromSettings];
}

/// Clears the recent searches or the recent replacement strings (the menu item's tag), as CotEditor's
/// "Clear Recent Searches" does.
- (void)clearHistory:(NSMenuItem *)sender
{
    if (sender.tag == 0)
        [self.settings clearFindHistory];
    else
        [self.settings clearReplaceHistory];
}

@end

@implementation TSAdvancedFindPanelController (History)

#pragma mark History

- (NSMenu *)historyMenuForField:(NSInteger)tag
{
    return [self historyMenuForField:tag width:NSWidth(self.findBox.frame) settings:self.findController.settings];
}

/// The recent searches (tag 0) or replacement strings (tag 1) of `settings` under a gray title, as in CotEditor,
/// one step smaller than a menu's own 13 points (the user found 13 points a step larger than CotEditor's history
/// menu). A recent search is as wide as `width`, the find field's.
- (NSMenu *)historyMenuForField:(NSInteger)tag width:(CGFloat)width settings:(TSAdvancedFindSettings *)settings
{
    BOOL find = tag == 0;
    TSHistoryMenuHandler *handler = [TSHistoryMenuHandler new];
    handler.settings = settings;
    handler.panel = settings == self.findController.settings ? self : nil;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    objc_setAssociatedObject(menu, TSHistoryMenuHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    menu.delegate = handler;
    menu.font = [NSFont menuFontOfSize:NSFont.systemFontSize - 1];
    menu.autoenablesItems = NO; // the clear item is off when there is nothing to clear
    [menu addItem:[NSMenuItem sectionHeaderWithTitle:find ? TSLocalized(@"AdvancedFind.FindHistory", @"Recent Searches")
                                                         : TSLocalized(@"AdvancedFind.ReplaceHistory", @"Recent Replacements")]];
    NSUInteger count = 0;
    if (find) {
        NSArray<TSAdvancedFindRecentSearch *> *searches = settings.recentSearches;
        count = searches.count;
        for (TSAdvancedFindRecentSearch *search in searches) {
            // The title is what type-select reads; the view shows the search.
            NSMenuItem *item = [menu addItemWithTitle:TSHistoryLine(search.findString) action:@selector(chooseRecentSearch:) keyEquivalent:@""];
            item.representedObject = search;
            item.target = handler;
            item.view = [[TSRecentSearchMenuItemView alloc] initWithSearch:search width:MAX(width, 220)];
        }
    } else {
        NSArray<NSString *> *history = settings.replaceHistory;
        count = history.count;
        for (NSString *string in history) {
            NSMenuItem *item = [menu addItemWithTitle:TSHistoryLine(string) action:@selector(chooseHistory:) keyEquivalent:@""];
            item.representedObject = string;
            item.toolTip = string;
            item.target = handler;
        }
    }
    if (count == 0)
        [menu addItemWithTitle:TSLocalized(@"AdvancedFind.NoHistory", @"No Recent Strings") action:NULL keyEquivalent:@""].enabled = NO;
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *clear = [menu addItemWithTitle:find ? TSLocalized(@"AdvancedFind.ClearFindHistory", @"Clear Recent Searches")
                                                    : TSLocalized(@"AdvancedFind.ClearReplaceHistory", @"Clear Recent Replacements")
                                        action:@selector(clearHistory:) keyEquivalent:@""];
    clear.tag = tag;
    clear.target = handler;
    clear.enabled = count > 0;
    return menu;
}

/// The recent searches or replacement strings of the field, under its icon.
- (void)showHistory:(NSButton *)sender
{
    NSMenu *menu = [self historyMenuForField:sender.tag];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4) inView:sender];
}

@end
