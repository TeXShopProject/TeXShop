// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSWindowTheme.h"
#import "TSThemeFileStore.h"
#import "globals.h"
#import "TSLibraryRepair.h"

static TSThemeFileStore *TSWindowThemeStore(void)
{
    NSURL *directory = [NSURL fileURLWithPath:[ColorPath stringByExpandingTildeInPath] isDirectory:YES];
    return [[TSThemeFileStore alloc] initWithDirectory:directory];
}

NSArray<NSString *> *TSWindowThemeTitles(void)
{
    return [TSWindowThemeStore() titles];
}

NSDictionary *TSWindowThemeColors(NSString *title)
{
    if (title.length == 0) return nil;
    NSDictionary *colors = [TSWindowThemeStore() readTitle:title];
    return [colors isKindOfClass:NSDictionary.class] ? colors : nil;
}

NSDictionary *TSWindowThemeUsableColors(NSString *title, NSString *reserve)
{
    if (title.length == 0) return nil;
    NSString *path = [[[ColorPath stringByExpandingTildeInPath] stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"];
    NSString *reservePath = [NSBundle.mainBundle pathForResource:reserve ofType:@"plist" inDirectory:@"Themes"];
    if (![NSFileManager.defaultManager fileExistsAtPath:path]) return nil;
    if (!TSLibraryFileIsUsable(path, reservePath, TSLibraryThemeCheck()))
        return reservePath ? [NSDictionary dictionaryWithContentsOfFile:reservePath] : nil;
    return [NSDictionary dictionaryWithContentsOfFile:path];
}

BOOL TSWindowThemeRestoreBundled(NSString *title)
{
    if (title.length == 0) return NO;
    NSString *bundled = TSBundledThemePath(title);
    if (bundled == nil) return NO;
    NSString *path = [[[ColorPath stringByExpandingTildeInPath] stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"];
    TSLibraryRestoreMissingFile(path, bundled, TSLibraryThemeCheck());
    return TSWindowThemeColors(title) != nil;
}

// The themes are the items between the first and the last separator.
void TSWindowThemeFillMenu(NSMenu *menu)
{
    NSInteger first = -1, last = -1;
    for (NSInteger i = 0; i < menu.numberOfItems; i++)
        if ([menu itemAtIndex:i].isSeparatorItem) {
            if (first < 0) first = i;
            last = i;
        }
    if (first < 0 || last <= first) return;
    // A menu that already lists these themes is left as it is: every change of the main menu has the keyboard
    // shortcuts and the macros looked at again.
    NSArray<NSString *> *titles = TSWindowThemeTitles();
    BOOL listed = (NSUInteger)(last - first - 1) == titles.count;
    for (NSInteger i = first + 1; listed && i < last; i++)
        listed = [titles[(NSUInteger)(i - first - 1)] isEqual:[menu itemAtIndex:i].representedObject];
    if (listed)
        return;
    for (NSInteger i = last - 1; i > first; i--)
        [menu removeItemAtIndex:i];
    NSInteger index = first + 1;
    for (NSString *title in titles) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:NSSelectorFromString(@"chooseWindowTheme:") keyEquivalent:@""];
        item.representedObject = title;
        [menu insertItem:item atIndex:index++];
    }
}

@interface TSWindowThemeMenuFiller : NSObject <NSMenuDelegate>
/// The document previewing themes while a Theme menu is open.
@property (nullable, strong) id<TSWindowThemePreviewing> previewing;
@end

@implementation TSWindowThemeMenuFiller
- (void)menuNeedsUpdate:(NSMenu *)menu
{
    TSWindowThemeFillMenu(menu);
}

// The document that choosing a theme would go to: that of the window with the keyboard.
static id<TSWindowThemePreviewing> _Nullable TSWindowThemePreviewTarget(void)
{
    id target = [NSApp targetForAction:NSSelectorFromString(@"chooseWindowTheme:") to:nil from:nil];
    return [target conformsToProtocol:@protocol(TSWindowThemePreviewing)] ? target : nil;
}

- (void)menu:(NSMenu *)menu willHighlightItem:(nullable NSMenuItem *)item
{
    id<TSWindowThemePreviewing> target = self.previewing ?: TSWindowThemePreviewTarget();
    if (target == nil)
        return;
    self.previewing = target;
    id title = item.representedObject;
    if (item.isEnabled && item.action == NSSelectorFromString(@"chooseWindowTheme:") && [title isKindOfClass:NSString.class])
        [target previewWindowTheme:title];
    else if (item.isEnabled && item.action == NSSelectorFromString(@"useDefaultTheme:"))
        [target previewWindowTheme:nil];
    else
        [target endWindowThemePreview];
}

// The item chosen, if any, is sent after the menu closes: it chooses its theme, which ends the preview first. The
// document is given back what it had only afterwards, so that a theme chosen is kept.
- (void)menuDidClose:(NSMenu *)menu
{
    id<TSWindowThemePreviewing> target = self.previewing;
    self.previewing = nil;
    if (target != nil)
        dispatch_async(dispatch_get_main_queue(), ^{
            [target endWindowThemePreview];
        });
}
@end

id<NSMenuDelegate> TSWindowThemeMenuDelegate(void)
{
    static TSWindowThemeMenuFiller *filler;
    if (filler == nil) filler = [TSWindowThemeMenuFiller new];
    return filler;
}

static NSMenuItem *TSWindowThemeMainMenuItem(NSMenu *menu, SEL action)
{
    for (NSMenuItem *item in menu.itemArray) {
        if (item.action == action) return item;
        NSMenuItem *found = item.hasSubmenu ? TSWindowThemeMainMenuItem(item.submenu, action) : nil;
        if (found != nil) return found;
    }
    return nil;
}

void TSWindowThemeInstallInMainMenu(NSMenu *mainMenu)
{
    NSMenuItem *standard = TSWindowThemeMainMenuItem(mainMenu, NSSelectorFromString(@"useDefaultTheme:"));
    standard.menu.delegate = TSWindowThemeMenuDelegate();
}

NSMenuToolbarItem *TSWindowThemeToolbarItem(void)
{
    NSMenuToolbarItem *item = [[NSMenuToolbarItem alloc] initWithItemIdentifier:TSWindowThemeToolbarID];
    NSString *label = NSLocalizedStringFromTable(@"tiLabelTSWindowTheme", @"ToolbarItems", @"Theme");
    if ([label isEqualToString:@"tiLabelTSWindowTheme"]) label = @"Theme";
    item.label = label;
    item.paletteLabel = label;
    item.toolTip = label;
    item.image = [NSImage imageWithSystemSymbolName:@"swatchpalette" accessibilityDescription:label];
    item.showsIndicator = YES;
    // The items keep the names of Source › Theme in the language of the menus.
    NSMenu *source = TSWindowThemeMainMenuItem(NSApp.mainMenu, NSSelectorFromString(@"useDefaultTheme:")).menu;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:label];
    NSArray<NSString *> *actions = @[@"useDefaultTheme:", @"editThemes:"];
    NSArray<NSString *> *fallback = @[@"Default Theme", @"Edit Themes…"];
    for (NSUInteger i = 0; i < actions.count; i++) {
        SEL action = NSSelectorFromString(actions[i]);
        NSString *title = nil;
        for (NSMenuItem *mainItem in source.itemArray)
            if (mainItem.action == action) title = mainItem.title;
        if (i == 1) {
            [menu addItem:[NSMenuItem separatorItem]];
            [menu addItem:[NSMenuItem separatorItem]];
        }
        [menu addItemWithTitle:title ?: fallback[i] action:action keyEquivalent:@""];
    }
    menu.delegate = TSWindowThemeMenuDelegate();
    item.menu = menu;
    return item;
}
