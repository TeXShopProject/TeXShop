#pragma once
// What the Matrix and LaTeX panels need from the application when a check loads them with their
// controllers: the factory defaults (LPanelOutlines; TS_FACTORY_DEFAULTS), atLeastMojave as
// TSAppDelegate sets it, and the pictures the panels name, which come from the application's asset catalog
// and are read here from Resources/Images.xcassets (TS_IMAGE_ASSETS), and the store of the LaTeX Panel's buttons
// over the catalog in the source tree (TS_LATEXPANEL_CATALOG; the generic icons beside it), the standard defaults and
// the isolated home.
// panel_environment in panel_sources.py sets the variables and an isolated home with ~/Library/TeXShop/MatrixPanel.
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TSLaTeXPanelStore.h"
#import "TSLaTeXPanelLayout.h"
extern BOOL atLeastMojave;
static IMP TSOriginalImageNamed;
// An image set as the asset catalog gives it: a PDF keeps its size in points and its vectors, and an image
// for dark appearance is drawn when the appearance in which the image is drawn is dark.
static NSImage *TSImageNamedFromAssets(id cls, SEL sel, NSString *name) {
    NSImage *image = ((NSImage *(*)(id, SEL, NSString *))TSOriginalImageNamed)(cls, sel, name);
    const char *assets = getenv("TS_IMAGE_ASSETS");
    if (image || !assets || !name.length) return image;
    NSString *set = [[@(assets) stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"imageset"];
    NSDictionary *contents = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[set stringByAppendingPathComponent:@"Contents.json"]] ?: [NSData data] options:0 error:nil];
    NSImage *light = nil, *dark = nil;
    for (NSDictionary *entry in contents[@"images"]) {
        if (!entry[@"filename"]) continue;
        NSImage *file = [[NSImage alloc] initWithContentsOfFile:[set stringByAppendingPathComponent:entry[@"filename"]]];
        NSImageRep *rep = file.representations.firstObject;
        if (!rep) continue;
        if (![rep isKindOfClass:NSPDFImageRep.class]) {
            CGFloat scale = [entry[@"scale"] isEqual:@"2x"] ? 2 : [entry[@"scale"] isEqual:@"3x"] ? 3 : 1;
            file.size = NSMakeSize(rep.pixelsWide / scale, rep.pixelsHigh / scale);
        }
        BOOL forDark = NO;
        for (NSDictionary *appearance in entry[@"appearances"])
            forDark = forDark || [appearance[@"value"] isEqual:@"dark"];
        if (forDark) dark = dark ?: file; else light = light ?: file;
    }
    if (!light) return nil;
    NSImage *result = light;
    if (dark)
        result = [NSImage imageWithSize:light.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
            BOOL isDark = [[NSAppearance.currentDrawingAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
            [(isDark ? dark : light) drawInRect:rect];
            return YES;
        }];
    [result setName:name];
    return result;
}
// The pictures of the asset catalog where a check gives TS_IMAGE_ASSETS, as the application has them; also for checks
// that record pictures of the settings (run-settings-product-shell.py, run-settings-sidebar.py).
static void TSInstallImageAssets(void) {
    if (!TSOriginalImageNamed)
        TSOriginalImageNamed = method_setImplementation(class_getClassMethod(NSImage.class, @selector(imageNamed:)), (IMP)TSImageNamedFromAssets);
}
static void TSInstallPanelEnvironment(void) {
    atLeastMojave = YES;
    const char *factory = getenv("TS_FACTORY_DEFAULTS");
    if (factory) [NSUserDefaults.standardUserDefaults registerDefaults:[NSDictionary dictionaryWithContentsOfFile:@(factory)] ?: @{}];
    const char *catalog = getenv("TS_LATEXPANEL_CATALOG");
    TSLaTeXPanelCatalog *buttons = catalog ? [[TSLaTeXPanelCatalog alloc] initWithContentsOfURL:[NSURL fileURLWithPath:@(catalog)]] : nil;
    // The generic icons beside the catalog, as the application has them.
    if (catalog)
        TSLaTeXPanelPictures.genericIconsFolder = [[[NSURL fileURLWithPath:@(catalog)] URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"GenericIcons" isDirectory:YES];
    if (buttons)
        [TSLaTeXPanelStore setSharedStore:[[TSLaTeXPanelStore alloc] initWithDefaults:NSUserDefaults.standardUserDefaults catalog:buttons
            libraryFolder:[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library"]]
             backupFolder:[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/TeXShop/Backups"]]]];
    TSInstallImageAssets();
}
