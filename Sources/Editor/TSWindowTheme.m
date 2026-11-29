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
    NSString *bundled = TSLibraryBundledPath([[@"Themes" stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"]);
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
    NSMutableArray *listed = [NSMutableArray array];
    for (NSInteger i = first + 1; i < last; i++)
        [listed addObject:[menu itemAtIndex:i].representedObject ?: NSNull.null];
    if ([listed isEqualToArray:titles])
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
@end

@implementation TSWindowThemeMenuFiller
- (void)menuNeedsUpdate:(NSMenu *)menu
{
    TSWindowThemeFillMenu(menu);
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
