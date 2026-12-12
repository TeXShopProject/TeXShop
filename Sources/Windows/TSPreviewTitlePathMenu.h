// SPDX-License-Identifier: GPL-2.0-or-later
#import <AppKit/AppKit.h>

// In preview windows outside document management, and in the window that shows the source and
// the Preview, the title can consume Command-clicks, right-clicks and Control-clicks without
// opening AppKit's path menu (observed on macOS 27).
// Redirect these clicks on the title text to the document icon, as the same kind of click, and
// let NSWindow handle them.
// AppKit still builds the menu, handles its items, and consults the window delegate.
//
// The title text follows the document icon in the title bar, at the icon's height. Its extent
// is measured from the title's width in the title bar fonts; it never reaches past the window's
// edge or into a toolbar item or a title bar accessory.
static inline BOOL TSPreviewTitlePathMenuPointIsInView(NSView *view, NSPoint point)
{
    if (view == nil || view.window == nil || view.isHiddenOrHasHiddenAncestor)
        return NO;
    return NSPointInRect(point, [view convertRect:view.bounds toView:nil]);
}

// The view of a toolbar item; a search item keeps its field in searchField.
static inline NSView *TSPreviewTitlePathMenuItemView(NSToolbarItem *item)
{
    if ([item isKindOfClass:NSSearchToolbarItem.class])
        return ((NSSearchToolbarItem *)item).searchField;
    return item.view;
}

static inline CGFloat TSPreviewTitlePathMenuTitleWidth(NSWindow *window)
{
    // Plain and Expanded title bars use the title bar font; a Unified title bar, where the title
    // shares the row with the toolbar, uses a larger semibold one.
    NSFont *font = [NSFont titleBarFontOfSize:0];
    NSWindowToolbarStyle style = window.toolbarStyle;
    if (window.toolbar.isVisible && (style == NSWindowToolbarStyleUnified || style == NSWindowToolbarStyleAutomatic))
        font = [NSFont systemFontOfSize:font.pointSize + 2 weight:NSFontWeightSemibold];
    return ceil([window.title sizeWithAttributes:@{NSFontAttributeName: font}].width);
}

// While the title is being renamed, the window's field editor edits a field in the title's row,
// outside the content view, the toolbar and the title bar accessories: these clicks go to the
// text being edited.
static inline BOOL TSPreviewTitlePathMenuTitleIsEdited(NSWindow *window, NSRect iconRect)
{
    NSResponder *responder = window.firstResponder;
    if (![responder isKindOfClass:NSText.class] || !((NSText *)responder).isFieldEditor)
        return NO;
    NSView *editor = (NSView *)responder;
    if (window.contentView && [editor isDescendantOf:window.contentView])
        return NO;
    NSRect editorRect = [editor convertRect:editor.bounds toView:nil];
    if (NSMaxY(editorRect) <= NSMinY(iconRect) || NSMinY(editorRect) >= NSMaxY(iconRect))
        return NO;
    for (NSToolbarItem *item in window.toolbar.items) {
        NSView *view = TSPreviewTitlePathMenuItemView(item);
        if (view && [editor isDescendantOf:view])
            return NO;
    }
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers)
        if (accessory.isViewLoaded && [editor isDescendantOf:accessory.view])
            return NO;
    return YES;
}

// The gap between the icon and the title text, and some room after the text's end.
static const CGFloat TSPreviewTitlePathMenuGap = 6;

static inline NSEvent *TSPreviewTitlePathMenuEvent(NSWindow *window, NSEvent *event)
{
    BOOL pathClick = event.type == NSEventTypeRightMouseDown
        || (event.type == NSEventTypeLeftMouseDown
            && (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)));
    if (!pathClick || window.representedURL == nil || window.titleVisibility != NSWindowTitleVisible
        || window.title.length == 0)
        return nil;

    NSButton *icon = [window standardWindowButton:NSWindowDocumentIconButton];
    if (icon == nil || icon.window != window || icon.isHiddenOrHasHiddenAncestor)
        return nil;
    NSPoint point = event.locationInWindow;
    NSRect iconRect = [icon convertRect:icon.bounds toView:nil];
    if (TSPreviewTitlePathMenuTitleIsEdited(window, iconRect))
        return nil;
    // Clicks on the icon itself use AppKit's handling.
    if (NSPointInRect(point, iconRect))
        return nil;
    // Exclude toolbar fields and other controls. The title is at the same height as the document icon.
    if (point.y < NSMinY(iconRect) || point.y > NSMaxY(iconRect))
        return nil;

    CGFloat extent = TSPreviewTitlePathMenuTitleWidth(window) + 2 * TSPreviewTitlePathMenuGap;
    CGFloat windowWidth = NSWidth(window.frame);
    BOOL rightToLeft = window.windowTitlebarLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
    CGFloat start = rightToLeft ? MAX(0, NSMinX(iconRect) - extent) : NSMaxX(iconRect);
    CGFloat end = rightToLeft ? NSMinX(iconRect) : MIN(windowWidth, NSMaxX(iconRect) + extent);
    if (point.x < start || point.x > end)
        return nil;

    // The button after the title of an autosaved document (its menu of versions, Rename and Move
    // To), toolbar items and title bar accessories that share the row keep their clicks.
    if (TSPreviewTitlePathMenuPointIsInView([window standardWindowButton:NSWindowDocumentVersionsButton], point))
        return nil;
    for (NSToolbarItem *item in window.toolbar.visibleItems)
        if (TSPreviewTitlePathMenuPointIsInView(TSPreviewTitlePathMenuItemView(item), point))
            return nil;
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers)
        if (accessory.isViewLoaded && TSPreviewTitlePathMenuPointIsInView(accessory.view, point))
            return nil;

    return [NSEvent mouseEventWithType:event.type
                            location:NSMakePoint(NSMidX(iconRect), NSMidY(iconRect))
                       modifierFlags:event.modifierFlags timestamp:event.timestamp
                        windowNumber:event.windowNumber context:nil eventNumber:event.eventNumber
                          clickCount:event.clickCount pressure:event.pressure];
}
