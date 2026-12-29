// SPDX-License-Identifier: GPL-2.0-or-later
// Real TSPreferences, its localized nibs, shell and lazy shortcut provider.
#import "TestAppKitIsolation.h"
#import "TSPreferences.h"
#import "TSPreferences+Panes.h"
#import "TSPreferences+LiveSettings.h"
#import "TSSettingsWindowController.h"
#import "TSShortcutPaneController.h"
#import "TSKeyboardShortcuts.h"
#import "TSDockIconController.h"
#import "TSDockIcon.h"
#import "globals.h"
#import "TSPreferenceProfile.h"
#import "TSPreferenceInput.h"
#import "TSAdvancedFindSettings.h"
#import "TSSourceFormatRanges.h"
#import "TSColorSupport.h"
#import "TSSettingsChangeNote.h"
#import "TSPrefPaneLayout.h"
#import "TSPreferenceKey.h"
#import "TSSpellingLanguage.h"
#import "TSLaTeXPanelPaneController.h"
#import "PanelEnvironment.h"
#import "TSLaTeXPanelButtonGrid.h"
#import "TSLaTeXPanelIconPicker.h"
#import "TSTestDocumentView.h"
#import "TSLaTeXPanelStore.h"
#import "TSSettingsSidebarRow.h"
#import "TSSettingsSearch.h"
#import "TSLaTeXPanelButtonGrid.h"
#import "TSLaTeXPanelCatalog.h"
#import "TSLaTeXPanelStore.h"
@interface TSPreferences (Probe)
- (BOOL)prepareSettingsWindow;
- (void)FillInColorWells;
- (void)configurePreferenceInputs;
- (void)updateControlsFromUserDefaults:(NSUserDefaults *)defaults;
- (void)applyEngineProfileValues:(NSDictionary<NSString *, id> *)values;
- (void)finishPreferencesForTermination;
- (void)showPreferences:(id)sender;
- (BOOL)commitPreferenceField:(NSControl *)field showError:(BOOL)show reflect:(BOOL)reflect;
- (void)controlTextDidChange:(NSNotification *)note;
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)editor;
- (void)refreshInheritedBracketColorWells;
@property(strong) TSSettingsWindowController *settingsController;
@end
@interface HelpDocuments:NSObject @end
@implementation HelpDocuments @end
static NSUInteger spellRefreshes;
@interface TSSpellSupport:NSObject @end
@implementation TSSpellSupport
+ (void)preferencesDidChange { spellRefreshes++; }
@end
// The text fields in a view and the views inside it.
static NSArray<NSTextField *> *TSTextFieldsIn(NSView *view)
{
 NSMutableArray<NSTextField *> *fields=[NSMutableArray array];
 if([view isKindOfClass:NSTextField.class])[fields addObject:(NSTextField *)view];
 for(NSView *subview in view.subviews)[fields addObjectsFromArray:TSTextFieldsIn(subview)];
 return fields;
}
@interface TSSettingsWindowController (Probe)
- (CGFloat)tableView:(NSTableView *)table heightOfRow:(NSInteger)row;
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row;
@property(readonly) NSSplitViewController *splitController;
@property(readonly) NSTableView *categoryTable;
@property(readonly) NSScrollView *contentScroll;
@property(readonly) NSSearchField *settingsSearchField;
@end
@interface ProductDockTile:NSObject
@property NSSize size;
@property(strong) NSView *contentView;
@property(copy) NSString *badgeLabel;
@end
@implementation ProductDockTile
- (void)display {}
@end
static ProductDockTile *testDockTile;
static id IsolatedProductDock(id object,SEL selector){return testDockTile;}
// Stands for the icon style of macOS, which a test must not change.
static NSColor *testIconStyle;
static NSString *testIconFile;
static NSImage *StyledIconForFile(id object,SEL selector,NSString *path){
 testIconFile=path;NSColor *style=testIconStyle;
 return [NSImage imageWithSize:NSMakeSize(32,32) flipped:NO drawingHandler:^BOOL(NSRect rect){[style setFill];NSRectFill(rect);return YES;}];
}
// A color of its own for each file: some icon styles of macOS show every color of the icon alike.
static NSImage *IconOfItsOwnForFile(id object,SEL selector,NSString *path){
 testIconFile=path;NSUInteger color=[TSDockIconColors() indexOfObject:path.lastPathComponent.stringByDeletingPathExtension];
 return [NSImage imageWithSize:NSMakeSize(32,32) flipped:NO drawingHandler:^BOOL(NSRect rect){[[NSColor colorWithDeviceRed:color/10.0 green:0.5 blue:0 alpha:1] setFill];NSRectFill(rect);return YES;}];
}
// The clear and tinted styles: macOS shows every color with hardly a difference.
static NSImage *NearlyAlikeIconForFile(id object,SEL selector,NSString *path){
 CGFloat green=[path.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"DockIconColors"]?0.5:0.52;
 return [NSImage imageWithSize:NSMakeSize(32,32) flipped:NO drawingHandler:^BOOL(NSRect rect){[[NSColor colorWithDeviceRed:0.5 green:green blue:0.5 alpha:1] setFill];NSRectFill(rect);return YES;}];
}
// The colors and TeXShop itself in styles of their own: macOS may have one of the pictures ready later.
static NSColor *testOwnIconStyle;
// How many more pictures of the test application macOS gives before both styles become blue; negative for no change.
static NSInteger testPicturesUntilNewStyle=-1;
static NSImage *LateIconForFile(id object,SEL selector,NSString *path){
 if(testPicturesUntilNewStyle>=0 && [path containsString:@"/Probe.app"] && testPicturesUntilNewStyle--==0)testIconStyle=testOwnIconStyle=NSColor.blueColor;
 NSColor *style=[path.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"DockIconColors"]?testIconStyle:testOwnIconStyle;
 return [NSImage imageWithSize:NSMakeSize(32,32) flipped:NO drawingHandler:^BOOL(NSRect rect){[style setFill];NSRectFill(rect);return YES;}];
}
@interface TestApplication:NSObject
@property(copy) NSString *bundleIdentifier;
@end
@implementation TestApplication
@end
static void Activate(NSString *identifier){
 TestApplication *application=[TestApplication new];application.bundleIdentifier=identifier;
 [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification object:NSWorkspace.sharedWorkspace userInfo:@{NSWorkspaceApplicationKey:application}];
 [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}
static NSMutableSet<NSString *> *testPreparedIcons;
static IMP realIconForFile;
static NSImage *RecordedIconForFile(id object,SEL selector,NSString *path){
 if(!NSThread.isMainThread)@synchronized(testPreparedIcons){[testPreparedIcons addObject:path.lastPathComponent.stringByDeletingPathExtension];}
 return ((NSImage *(*)(id,SEL,NSString *))realIconForFile)(object,selector,path);
}
static BOOL ShowsIconStyle(NSImage *image){
 NSBitmapImageRep *rep=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
 NSColor *color=[[rep colorAtX:rep.pixelsWide/2 y:rep.pixelsHigh/2] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
 return (color.redComponent>0.5)==[testIconStyle isEqual:NSColor.redColor] && (color.blueComponent>0.5)==[testIconStyle isEqual:NSColor.blueColor];
}
static NSBundle *fixture;
static id MainBundle(id object,SEL selector){return fixture;}
static void Check(BOOL yes,NSString *reason){if(!yes){fprintf(stderr,"FAIL: %s\n",reason.UTF8String);exit(1);}}
void TSTestUnexpectedCriticalSheet(NSString *title,NSString *defaultButton,NSString *alternateButton,NSString *otherButton,NSWindow *window,id delegate,SEL didEnd,SEL didDismiss,void *context,NSString *format,...) { Check(NO,@"Encoding change must not present a critical alert sheet"); }
// Dictionary choices: language names for the checker's identifiers, identifiers
// stored, automatic detection in every localization, and stored values from
// earlier versions selected. The checker's language itself is never changed.
static void CheckSpellingDictionary(TSPreferences *owner,NSPopUpButton *dictionary) {
 NSDictionary *saved=[TSIsolatedAppKitDefaults.values copy];
 NSArray<NSString *> *languages=NSSpellChecker.sharedSpellChecker.availableLanguages;
 NSString *before=NSSpellChecker.sharedSpellChecker.language;
 [TSIsolatedAppKitDefaults setBool:YES forKey:spellingAutomaticDefaultKey];
 [owner updateSettingsCategory:TSSettingsCategorySpelling fromDefaults:TSIsolatedAppKitDefaults];
 Check(languages.count>0 && dictionary.numberOfItems==(NSInteger)languages.count+1 && [dictionary itemAtIndex:0].representedObject==nil && dictionary.indexOfSelectedItem==0,@"Dictionary lists the automatic choice and every checker language");
 for(NSUInteger i=0;i<languages.count;i++){
  NSMenuItem *item=[dictionary itemAtIndex:(NSInteger)i+1];
  Check([item.representedObject isEqual:languages[i]] && [item.toolTip isEqual:languages[i]],@"Each dictionary choice keeps the checker's identifier");
  Check([item.title hasPrefix:TSSpellingLanguageDisplayName(languages[i])] && ![item.title isEqual:languages[i]],@"Each dictionary choice shows the language's name");
 }
 NSString *english=TSSpellingLanguageMatching(@"en",languages);
 if(english){
  Check([[dictionary itemAtIndex:[dictionary indexOfItemWithRepresentedObject:english]].title isEqual:@"English (United States)"],@"The checker's en is shown as U.S. English");
 }
 __block NSUInteger posted=0;
 id observer=[NSNotificationCenter.defaultCenter addObserverForName:TSSpellingLanguageChangedNotification object:owner queue:nil usingBlock:^(NSNotification *note){posted++;}];
 NSString *chosen=english ?: languages.firstObject;
 [dictionary selectItemAtIndex:[dictionary indexOfItemWithRepresentedObject:chosen]];
 Check([NSApp sendAction:dictionary.action to:dictionary.target from:dictionary],@"Dictionary popup action is connected");
 Check(![TSIsolatedAppKitDefaults boolForKey:spellingAutomaticDefaultKey] && [[TSIsolatedAppKitDefaults stringForKey:spellingLanguageDefaultKey] isEqual:chosen] && posted==1,@"A dictionary choice stores its identifier and tells open documents once");
 [dictionary selectItemAtIndex:0];[NSApp sendAction:dictionary.action to:dictionary.target from:dictionary];
 Check([TSIsolatedAppKitDefaults boolForKey:spellingAutomaticDefaultKey] && posted==2,@"The automatic choice chooses automatic detection in this localization");
 [NSNotificationCenter.defaultCenter removeObserver:observer];
 [TSIsolatedAppKitDefaults setBool:NO forKey:spellingAutomaticDefaultKey];
 NSMutableDictionary *expected=[NSMutableDictionary dictionary];
 if(english){expected[@"en_US"]=english;expected[@"en-US"]=english;expected[@"English"]=english;}
 expected[chosen]=chosen;
 for(NSString *stored in expected){
  [TSIsolatedAppKitDefaults setObject:stored forKey:spellingLanguageDefaultKey];
  [owner updateSettingsCategory:TSSettingsCategorySpelling fromDefaults:TSIsolatedAppKitDefaults];
  Check([dictionary.selectedItem.representedObject isEqual:expected[stored]] && dictionary.numberOfItems==(NSInteger)languages.count+1,@"A stored identifier selects the checker's language");
 }
 [TSIsolatedAppKitDefaults setObject:NSLocalizedString(@"Automatic Language",@"") forKey:spellingLanguageDefaultKey];
 [owner updateSettingsCategory:TSSettingsCategorySpelling fromDefaults:TSIsolatedAppKitDefaults];
 Check(dictionary.indexOfSelectedItem==0,@"A stored automatic title from an earlier beta is automatic detection");
 for(NSUInteger pass=0;pass<2;pass++){
  [TSIsolatedAppKitDefaults setObject:@"tlh_XX" forKey:spellingLanguageDefaultKey];
  [owner updateSettingsCategory:TSSettingsCategorySpelling fromDefaults:TSIsolatedAppKitDefaults];
  Check(dictionary.numberOfItems==(NSInteger)languages.count+2 && [dictionary.selectedItem.representedObject isEqual:@"tlh_XX"] && dictionary.indexOfSelectedItem==dictionary.numberOfItems-1,@"A dictionary that is not installed stays the visible choice once");
 }
 [NSApp sendAction:dictionary.action to:dictionary.target from:dictionary];
 Check([[TSIsolatedAppKitDefaults stringForKey:spellingLanguageDefaultKey] isEqual:@"tlh_XX"] && ![TSIsolatedAppKitDefaults boolForKey:spellingAutomaticDefaultKey],@"Choosing the missing dictionary again keeps it");
 Check([NSSpellChecker.sharedSpellChecker.language isEqual:before],@"Settings never change the checker's language");
 TSIsolatedAppKitDefaults.values=[saved mutableCopy];
 [owner updateSettingsCategory:TSSettingsCategorySpelling fromDefaults:TSIsolatedAppKitDefaults];
 puts("PASS: dictionary language names, stored identifiers, automatic choice, earlier stored values and missing dictionaries");
}
static NSView *Find(NSView *view,NSString *identifier){if([view.identifier isEqual:identifier])return view;for(NSView *child in view.subviews){NSView *found=Find(child,identifier);if(found)return found;}return nil;}
// Every row name and note, and the category summary, shows its whole text: as tall as the same text wraps at its width, inside the pane.
static void CheckCatalogTextFits(NSView *view,NSView *pane,NSString *category){
 if(view.hidden)return;
 if([view isKindOfClass:NSTextField.class] && ([view.identifier isEqual:@"label.catalog-row"] || [view.identifier isEqual:@"note.catalog-row"] || [view.identifier isEqual:@"category.description"]) && [(NSTextField *)view stringValue].length){
  NSTextField *field=(NSTextField *)view;NSTextField *measure=[NSTextField wrappingLabelWithString:field.stringValue];measure.font=field.font;
  CGFloat needed=ceil([measure.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(field.bounds),CGFLOAT_MAX)].height);
  NSRect frame=[field convertRect:field.bounds toView:pane];
  Check(NSWidth(field.bounds)>0 && needed<=NSHeight(field.bounds)+1 && NSContainsRect(NSInsetRect(pane.bounds,-1,-1),frame),[NSString stringWithFormat:@"Whole row text shows in %@: %@ needs %.1f, has %@",category,field.stringValue,needed,NSStringFromRect(frame)]);
 }
 for(NSView *child in view.subviews)CheckCatalogTextFits(child,pane,category);
}
static void Save(NSView *v,NSString *path){[v layoutSubtreeIfNeeded];[v display];NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];[v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];NSImage *image=[[NSImage alloc]initWithSize:v.bounds.size];[image lockFocus];[v.effectiveAppearance performAsCurrentDrawingAppearance:^{[NSColor.windowBackgroundColor setFill];NSRectFill(NSMakeRect(0,0,v.bounds.size.width,v.bounds.size.height));}];NSImage *capture=[[NSImage alloc]initWithSize:v.bounds.size];[capture addRepresentation:rep];[capture drawInRect:NSMakeRect(0,0,v.bounds.size.width,v.bounds.size.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];[image unlockFocus];NSData *tiff=image.TIFFRepresentation;if(tiff==nil)abort();NSBitmapImageRep *opaque=[[NSBitmapImageRep alloc]initWithData:tiff];[[opaque representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:path atomically:YES];}
static void SaveNote(TSSettingsWindowController *shell,NSView *row,NSString *directory,NSString *name) {
 if(!directory)return;
 for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
  shell.window.appearance=[NSAppearance appearanceNamed:appearance];[shell.window.contentView layoutSubtreeIfNeeded];
  Save(row,[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"notice-%@-%@.png",name,appearance]]);
 }
}
#include "SettingsOwnerEditing.inc"
#include "SettingsOwnerEffects.inc"
#include "SettingsOwnerPresentation.inc"
#include "SettingsOwnerInvisible.inc"
#include "SettingsOwnerRuntime.inc"
#include "SettingsOwnerSpelling.inc"
#include "SettingsSidebar.m"
#include "SettingsOwnerLifecycle.inc"
#include "SettingsDocumentFont.inc"
#include "SettingsOwnerSearch.inc"
#include "SettingsOwnerThemeWells.inc"
#include "SettingsOwnerOpacity.inc"
#include "SettingsVisibleText.inc"
int main(int argc,char **argv){@autoreleasepool{
 TSInstallAppKitIsolation();[NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
 TSInstallImageAssets();
 testDockTile=[ProductDockTile new];testDockTile.size=NSMakeSize(128,128);testDockTile.badgeLabel=@"7";
 TSReplaceTestMethod(class_getInstanceMethod(NSApplication.class,@selector(dockTile)),(IMP)IsolatedProductDock);
 fixture=[NSBundle bundleWithPath:@(argv[1])];
 ColorPath=[fixture.resourcePath stringByAppendingPathComponent:@"Themes"];[NSFileManager.defaultManager createDirectoryAtPath:ColorPath withIntermediateDirectories:YES attributes:nil error:NULL];
 for(NSString *name in @[@"LiteTheme",@"DarkTheme"])[NSFileManager.defaultManager copyItemAtPath:[fixture pathForResource:name ofType:@"plist" inDirectory:@"Themes"] toPath:[ColorPath stringByAppendingPathComponent:[name stringByAppendingString:@".plist"]] error:NULL];Check(fixture!=nil,@"Localized product fixture loads");
 method_setImplementation(class_getClassMethod(NSBundle.class,@selector(mainBundle)),(IMP)MainBundle);
 NSMenu *main=[NSMenu new],*commands=[NSMenu new];NSMenuItem *top=[[NSMenuItem alloc]initWithTitle:@"Commands" action:NULL keyEquivalent:@""];top.submenu=commands;[main addItem:top];
 for(NSString *title in @[@"Typeset",@"Save",@"Print"]){NSMenuItem *item=[[NSMenuItem alloc]initWithTitle:title action:@selector(description) keyEquivalent:@""];item.identifier=[@"TSShortcut.test." stringByAppendingString:title];[commands addItem:item];}NSApp.mainMenu=main;
 [[TSKeyboardShortcuts sharedController]startObservingMenu];
 NSDictionary *factory=[NSDictionary dictionaryWithContentsOfURL:[fixture URLForResource:@"FactoryDefaults" withExtension:@"plist" subdirectory:@"Defaults"]];Check(factory.count>100,@"Factory defaults fixture is complete");[TSIsolatedAppKitDefaults registerDefaults:factory];
 [TSIsolatedAppKitDefaults setObject:[NSArchiver archivedDataWithRootObject:[NSFont userFontOfSize:12]] forKey:DocumentFontKey];
 TSSettingsRememberLaunchValue(AutoSaveEnabledKey,@([TSIsolatedAppKitDefaults boolForKey:AutoSaveEnabledKey]));TSSettingsRememberLaunchValue(FindMethodKey,@([TSIsolatedAppKitDefaults integerForKey:FindMethodKey]));
 // First launch applies the chosen engine profile before Settings has ever been opened: the window and its controls do not exist yet.
 {
  TSPreferences *firstLaunch=[TSPreferences new];NSDictionary *before=[TSIsolatedAppKitDefaults dictionaryRepresentation];
  // A new user's source font, which registerFactoryDefaults saves: the monospaced system font of 13 points.
  Check([firstLaunch.documentFont.fontName isEqual:[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular].fontName] && firstLaunch.documentFont.pointSize==13,@"A new user gets the monospaced system font of 13 points");
  @try{[firstLaunch applyEngineProfileValues:TSEngineProfileValues(TSEngineProfilePdfLaTeX,NO)];}
  @catch(NSException *e){Check(NO,[@"First-launch profile without the Settings window throws: " stringByAppendingString:e.reason]);}
  NSDictionary *values=TSEngineProfileValues(TSEngineProfilePdfLaTeX,NO);
  for(NSString *key in values){Check([[TSIsolatedAppKitDefaults objectForKey:key]isEqual:values[key]],@"The first-launch profile is written without the Settings window");
   if(before[key])[TSIsolatedAppKitDefaults setObject:before[key] forKey:key];else[TSIsolatedAppKitDefaults removeObjectForKey:key];}
 }
 TSPreferences *owner=[TSPreferences new];Check([owner prepareSettingsWindow],@"Production preference owner prepares its own window");[owner configurePreferenceInputs];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
 // Populate the production theme wells from a bundled theme; user theme files
 // and settings are neither read nor written for the comparison screenshots.
 NSDictionary *theme=[NSDictionary dictionaryWithContentsOfURL:[fixture URLForResource:@"LiteTheme" withExtension:@"plist" subdirectory:@"Themes"]];Check(theme.count>10,@"Bundled theme fixture loads");[owner setValue:[theme mutableCopy] forKey:@"EditingColors"];
 for(NSString *name in @[@"LiteStyle",@"DarkStyle"]){NSPopUpButton *menu=[owner valueForKey:name];[menu removeAllItems];[menu addItemsWithTitles:@[@"LiteTheme",@"DarkTheme"]];[menu selectItemAtIndex:[name isEqual:@"DarkStyle"]?1:0];}
 [owner FillInColorWells];
 // A theme file changed elsewhere so that a color is missing: saving another color of the theme completes, the well
 // shows the built-in color, and the missing color is not written into the file. Changed so that a color is not one
 // TeXShop can read (as its check at launch finds it): the save fails, says so in an alert caught here before it is
 // shown, and the file stays as it is.
 {
  __block NSMutableArray<NSString *> *saveAlerts=[NSMutableArray array];
  Method sheet=class_getInstanceMethod(NSAlert.class,@selector(beginSheetModalForWindow:completionHandler:));
  IMP shown=method_setImplementation(sheet,imp_implementationWithBlock(^(NSAlert *alert,NSWindow *window,id handler){[saveAlerts addObject:alert.messageText?:@""];}));
  [owner setValue:@"DarkTheme" forKey:@"editingThemeTitle"];
  NSString *path=[ColorPath stringByAppendingPathComponent:@"DarkTheme.plist"];NSDictionary *original=[NSDictionary dictionaryWithContentsOfFile:path];
  Check(original[@"EditorBackground"]!=nil,@"The dark theme fixture has a background color");
  NSDictionary *broken=@{@"empty":@[],@"number":@3,@"short":@[@0.5],@"text":@[@"red",@"green",@"blue",@1]};
  for(NSString *kind in @[@"missing",@"empty",@"number",@"short",@"text",@"nothing"]){
   [original writeToFile:path atomically:YES];[owner themeListDidChooseTitle:@"DarkTheme"];
   NSMutableDictionary *changed=[original mutableCopy];
   if([kind isEqual:@"missing"])[changed removeObjectForKey:@"EditorBackground"];
   else if([kind isEqual:@"nothing"])[changed removeAllObjects];
   else changed[@"EditorBackground"]=broken[kind];
   [changed writeToFile:path atomically:YES];
   NSMutableDictionary *edit=[owner valueForKey:@"EditingColors"];edit[@"EditorText"]=@[@0.5,@0.3,@0.2,@1];
   @try{[owner SaveEditedStyle:nil];}
   @catch(NSException *e){Check(NO,[NSString stringWithFormat:@"Saving a color of a theme whose background is %@ throws: %@",kind,e.reason]);}
   NSDictionary *disk=[NSDictionary dictionaryWithContentsOfFile:path];
   BOOL readable=[kind isEqual:@"missing"] || [kind isEqual:@"nothing"];
   if(readable)
    Check([disk[@"EditorText"] isEqual:(@[@0.5,@0.3,@0.2,@1])] && (changed[@"EditorBackground"]==nil ? disk[@"EditorBackground"]==nil : [disk[@"EditorBackground"] isEqual:changed[@"EditorBackground"]]),
          [NSString stringWithFormat:@"A theme whose background is %@ gets the new text color and keeps its background as it is",kind]);
   else
    Check([disk isEqual:changed] && saveAlerts.count>0 && ![[owner valueForKey:@"EditingColors"][@"EditorText"] isEqual:(@[@0.5,@0.3,@0.2,@1])],
          [NSString stringWithFormat:@"A theme whose background is %@ is not written into, and the failure is told",kind]);
   NSColorWell *background=[owner valueForKey:@"SourceBackgroundColorWell"];
   Check(background.color!=nil && (!readable || [[owner valueForKey:@"EditingColors"] isEqual:disk]),[NSString stringWithFormat:@"The background well shows a color when the background is %@",kind]);
  }
  method_setImplementation(sheet,shown);
  [original writeToFile:path atomically:YES];[owner setValue:@"LiteTheme" forKey:@"editingThemeTitle"];
  [owner setValue:[theme mutableCopy] forKey:@"EditingColors"];[owner setValue:nil forKey:@"lastSavedEditingColors"];[owner FillInColorWells];
 }
 // The wells show the colors drawn: every bundled theme and one of the user's own with white text, without one to three
 // of the colors that go in pairs, in the light and the dark Settings window (once, in Japanese).
 if(getenv("TS_TEST_BUNDLED_THEMES") && [fixture.bundlePath.lastPathComponent isEqual:@"ja.bundle"]){
  NSString *folder=@(getenv("TS_TEST_BUNDLED_THEMES"));NSMutableDictionary *named=[NSMutableDictionary dictionary];
  for(NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL])
   if([file hasSuffix:@".plist"])named[file.stringByDeletingPathExtension]=[NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:file]];
  NSMutableDictionary *mine=[named[@"LiteTheme"] mutableCopy];
  for(NSString *key in @[@"EditorText",@"ConsoleText",@"LogText",@"EditorInsertionPoint"])mine[key]=@[@1,@1,@1,@1];
  for(NSString *key in @[@"EditorBackground",@"ConsoleBackground",@"LogBackground",@"EntryColor"])mine[key]=@[@0.1,@0.1,@0.1,@1];
  named[@"Mine"]=mine;Check(named.count>=10,@"The bundled themes are there");
  NSMutableDictionary *noActiveLine=[named[@"LiteTheme"] mutableCopy];[noActiveLine removeObjectForKey:@"EntryColor"];named[@"LiteTheme without an active line"]=noActiveLine;
  NSDictionary *wellsByKey=@{@"EditorText":@"SourceTextColorWell",@"EditorBackground":@"SourceBackgroundColorWell",@"EditorInsertionPoint":@"SourceInsertionPointColorWell",
                             @"EntryColor":@"EntryColorWell",@"ConsoleText":@"ConsoleTextColorWell",@"ConsoleBackground":@"ConsoleBackgroundColorWell",
                             @"LogText":@"LogTextColorWell",@"LogBackground":@"LogBackgroundColorWell"};
  NSArray *keys=@[@"EditorText",@"EditorBackground",@"EditorInsertionPoint",@"EntryColor",@"ConsoleText",@"ConsoleBackground",@"LogText",@"LogBackground"];
  // Every set of one to three lacking colors (a theme may never have had some, as the company theme "Old" has no
  // active line, and may lose others).
  NSMutableArray *losses=[NSMutableArray array];
  for(NSUInteger bits=1;bits<(1u<<keys.count);bits++){
   NSMutableArray *lost=[NSMutableArray array];for(NSUInteger i=0;i<keys.count;i++)if(bits&(1u<<i))[lost addObject:keys[i]];
   if(lost.count<=3)[losses addObject:lost];
  }
  NSAppearance *savedAppearance=owner.settingsController.window.appearance;
  TSColorSupport *colors=[TSColorSupport sharedInstance];NSUInteger compared=0;
  for(NSString *name in named)for(NSAppearanceName appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua])for(NSArray *lost in losses){
   owner.settingsController.window.appearance=[NSAppearance appearanceNamed:appearance];BOOL dark=[appearance isEqual:NSAppearanceNameDarkAqua];
   NSMutableDictionary *edited=[named[name] mutableCopy];[edited removeObjectsForKeys:lost];
   [owner setValue:[edited mutableCopy] forKey:@"EditingColors"];[owner FillInColorWells];
   for(NSString *key in keys){
    NSColor *shown=[[[owner valueForKey:wellsByKey[key]] color] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor *drawn=[[colors opaqueColorForKey:key fromDictionary:edited isWindowDark:dark] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    // A theme whose cursor uses the system color shows the system's cursor color, as the window draws it.
    if([key isEqual:@"EditorInsertionPoint"]&&[edited[@"EditorInsertionPointUsesSystemColor"] isKindOfClass:NSNumber.class]&&[edited[@"EditorInsertionPointUsesSystemColor"] boolValue]){
     __block NSColor *system=nil;[[NSAppearance appearanceNamed:appearance] performAsCurrentDrawingAppearance:^{system=[NSColor.textInsertionPointColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];}];drawn=system;
    }
    Check(shown && drawn && fabs(shown.redComponent-drawn.redComponent)<1e-4 && fabs(shown.greenComponent-drawn.greenComponent)<1e-4 && fabs(shown.blueComponent-drawn.blueComponent)<1e-4,
          [NSString stringWithFormat:@"The %@ well shows the color drawn (%@ without %@, %@)",key,name,[lost componentsJoinedByString:@"+"],appearance]);
    compared++;
   }
  }
  owner.settingsController.window.appearance=savedAppearance;
  [owner setValue:[theme mutableCopy] forKey:@"EditingColors"];[owner FillInColorWells];
  printf("PASS: %lu wells of %lu themes without one to three paired colors, in both appearances, show the colors drawn\n",(unsigned long)compared,(unsigned long)named.count);
 }
 Check([factory[AutoSaveEnabledKey] isEqual:@"YES"] && ![[owner valueForKey:@"keepBackupButton"]isEnabled],@"Factory string YES disables backup at first opening");
 TSSettingsWindowController *shell=owner.settingsController;Check(shell.categoryIdentifiers.count==11,@"Eleven approved categories");
 // Each category refresh is independent; repeated refresh cannot persist values.
 NSArray<NSArray<NSString *> *> *refreshCases=@[
  @[@"general",@"UseExternalEditor",@"externalEditorButton"],
  @[@"documents",@"AutomaticUTF8MACtoUTF8Conversion",@"convertUTFButton"],
  @[@"editor",@"LineNumberEnabled",@"lineNumberButton"],
  @[@"spelling",@"AutomaticSpellingCorrectionEnabled",@"autoSpellCorrectButton"],
  @[@"preview",@"NoScrollPageTurn",@"scrollPageTurnButton"],
  @[@"console",@"SameFontForMacro",@"macroButton"],
  @[@"keyboard",@"AutoCompleteEnabled",@"autoCompleteButton"],
  @[@"updates",@"SUScheduledCheckInterval",@"sparkleAutomaticButton"]
 ];
 // Sparkle's Boolean key is independent of its interval key.
 NSMutableArray *reviewedCases=[refreshCases mutableCopy];reviewedCases[reviewedCases.count-1]=@[@"updates",SparkleAutomaticUpdateKey,@"sparkleAutomaticButton"];
 for(NSArray<NSString *> *entry in reviewedCases){
  NSString *category=entry[0],*key=entry[1];id cell=[owner valueForKey:entry[2]];Check(cell!=nil,@"Refresh fixture names a real outlet");
  id original=[TSIsolatedAppKitDefaults objectForKey:key];BOOL wanted=![[cell valueForKey:@"state"] boolValue];
  // Turn pages by scrolling shows the opposite of the value it stores.
  BOOL opposite=[key isEqual:@"NoScrollPageTurn"];
  if(opposite){
   Check([[cell valueForKey:@"state"]boolValue],@"Turn pages by scrolling is on by default");
   [cell setState:NSControlStateValueOff];[owner scrollPageTurnChanged:cell];Check([TSIsolatedAppKitDefaults boolForKey:key],@"Turning off Turn pages by scrolling stops scrolling at the edge");
   [cell setState:NSControlStateValueOn];[owner scrollPageTurnChanged:cell];Check(![TSIsolatedAppKitDefaults boolForKey:key],@"Turning on Turn pages by scrolling lets scrolling turn pages");
  }
  [TSIsolatedAppKitDefaults setBool:opposite?!wanted:wanted forKey:key];NSDictionary *baseline=[TSIsolatedAppKitDefaults dictionaryRepresentation];
  [owner updateSettingsCategory:[category isEqual:@"general"]?@"documents":@"general" fromDefaults:TSIsolatedAppKitDefaults];
  Check([[cell valueForKey:@"state"]boolValue]!=wanted,@"Unrelated category refresh preserves this category's controls");
  [owner updateSettingsCategory:category fromDefaults:TSIsolatedAppKitDefaults];
  Check([[cell valueForKey:@"state"]boolValue]==wanted,@"Category refresh reads its effective defaults");
  Check([[TSIsolatedAppKitDefaults dictionaryRepresentation]isEqual:baseline],@"Refreshing a category writes no settings");
  if(original)[TSIsolatedAppKitDefaults setObject:original forKey:key];else[TSIsolatedAppKitDefaults removeObjectForKey:key];
  [owner updateSettingsCategory:category fromDefaults:TSIsolatedAppKitDefaults];
 }
 // Prerelease updates are refreshed from defaults and do not depend on automatic checks.
 {
  NSButton *prerelease=[owner valueForKey:@"sparklePrereleaseButton"];Check(prerelease!=nil,@"The prerelease switch has its owner");
  id originalPrerelease=[TSIsolatedAppKitDefaults objectForKey:SparklePrereleaseUpdatesKey],originalAutomatic=[TSIsolatedAppKitDefaults objectForKey:SparkleAutomaticUpdateKey];
  for(NSNumber *on in @[@YES,@NO])for(NSNumber *automatic in @[@YES,@NO]){
   [TSIsolatedAppKitDefaults setBool:on.boolValue forKey:SparklePrereleaseUpdatesKey];[TSIsolatedAppKitDefaults setBool:automatic.boolValue forKey:SparkleAutomaticUpdateKey];
   [owner updateSettingsCategory:TSSettingsCategoryUpdates fromDefaults:TSIsolatedAppKitDefaults];
   Check((prerelease.state==NSControlStateValueOn)==on.boolValue && prerelease.enabled,[NSString stringWithFormat:@"Prerelease switch shows %@ and stays enabled with automatic checks %@",on,automatic]);
  }
  if(originalPrerelease)[TSIsolatedAppKitDefaults setObject:originalPrerelease forKey:SparklePrereleaseUpdatesKey];else[TSIsolatedAppKitDefaults removeObjectForKey:SparklePrereleaseUpdatesKey];
  if(originalAutomatic)[TSIsolatedAppKitDefaults setObject:originalAutomatic forKey:SparkleAutomaticUpdateKey];else[TSIsolatedAppKitDefaults removeObjectForKey:SparkleAutomaticUpdateKey];
  [owner updateSettingsCategory:TSSettingsCategoryUpdates fromDefaults:TSIsolatedAppKitDefaults];
 }
 NSPopUpButton *dictionary=[owner valueForKey:@"dictionaryPopup"];
 NSArray *dictionaryTitles=dictionary.itemTitles;
 [dictionary addItemWithTitle:@"Unavailable dictionary fixture"];
 for(NSUInteger pass=0;pass<3;pass++)[owner updateSettingsCategory:TSSettingsCategorySpelling fromDefaults:TSIsolatedAppKitDefaults];
 Check([dictionary.itemTitles isEqual:dictionaryTitles],@"Repeated refresh does not append duplicate dictionary choices");
 Check([dictionary.itemTitles.firstObject isEqual:NSLocalizedString(@"Automatic Language",@"")],@"Dictionary automatic choice uses the current language");
 CheckSpellingDictionary(owner,dictionary);
 for(NSNumber *value in @[@NO,@YES]){
  [TSIsolatedAppKitDefaults setBool:value.boolValue forKey:SourceAndPreviewInSameWindowKey];
  [TSIsolatedAppKitDefaults setBool:value.boolValue forKey:SwitchSidesKey];
  [owner updateSettingsCategory:TSSettingsCategoryGeneral fromDefaults:TSIsolatedAppKitDefaults];
  Check([[owner valueForKey:@"useOneWindowButton"]state]==value.boolValue && [[owner valueForKey:@"useTwoWindowsButton"]state]!=value.boolValue,@"Both detached window-style radio cells refresh");
  Check([[owner valueForKey:@"useRightSourceButton"]state]==value.boolValue && [[owner valueForKey:@"useLeftSourceButton"]state]!=value.boolValue,@"Both detached source-side radio cells refresh");
 }
 [TSIsolatedAppKitDefaults setObject:factory[SourceAndPreviewInSameWindowKey] ?: @NO forKey:SourceAndPreviewInSameWindowKey];
 [TSIsolatedAppKitDefaults setObject:factory[SwitchSidesKey] ?: @NO forKey:SwitchSidesKey];
 [owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
 NSData *dependencyData=[NSData dataWithContentsOfURL:[fixture URLForResource:@"SettingsDependencies" withExtension:@"json"]];
 NSDictionary *dependencyLedger=[NSJSONSerialization JSONObjectWithData:dependencyData options:0 error:NULL];Check([dependencyLedger[@"rules"]count]==16,@"Independent dependency ledger loads");
 for(NSDictionary *rule in dependencyLedger[@"rules"]){
  NSString *key=rule[@"key"],*category=rule[@"category"];id original=[TSIsolatedAppKitDefaults objectForKey:key];
  for(NSNumber *value in rule[@"values"]){
   [TSIsolatedAppKitDefaults setObject:value forKey:key];[owner updateSettingsCategory:category fromDefaults:TSIsolatedAppKitDefaults];
   id normalized=[rule[@"value_kind"]isEqual:@"boolean"]?@([value boolValue]):[rule[@"value_kind"]isEqual:@"completion_trigger"]?value:@([value integerValue]);
   BOOL enabled=[rule[@"enabled_values"]containsObject:normalized];
   for(NSString *outlet in rule[@"outlets"]){NSControl *control=[owner valueForKey:outlet];Check(control!=nil && control.enabled==enabled,[NSString stringWithFormat:@"Ledger dependency %@=%@ -> %@",key,value,outlet]);}
   NSArray *labelRows=rule[@"label_rows"] ?: ([rule[@"label_row"]isKindOfClass:NSString.class]?@[rule[@"label_row"]]:@[]);
   for(NSString *labelRow in labelRows){
    NSView *row=Find([shell viewForCategoryIdentifier:category],labelRow);NSTextField *label=(NSTextField *)Find(row,@"label.catalog-row");
    Check(label!=nil && label.enabled==enabled,[NSString stringWithFormat:@"Dependent row %@ follows %@=%@",labelRow,key,value]);
    Check([label.textColor isEqual:enabled?NSColor.labelColor:NSColor.disabledControlTextColor],@"Dependent name uses the actual enabled or disabled text color");
    if(argc>2){
     [shell selectCategoryIdentifier:category];
     SaveNote(shell,row,@(argv[2]),[NSString stringWithFormat:@"dependency-%@-%@-%@",key,value,labelRow]);
    }
   }
  }
  if(original)[TSIsolatedAppKitDefaults setObject:original forKey:key];else[TSIsolatedAppKitDefaults removeObjectForKey:key];
  [owner updateSettingsCategory:category fromDefaults:TSIsolatedAppKitDefaults];
 }

 [[TSDockIconController sharedController]installInPreferencesPane:[shell viewForCategoryIdentifier:TSSettingsCategoryAppearance]];
 [shell beginSession];NSDictionary *saved=[TSIsolatedAppKitDefaults dictionaryRepresentation];
 for(NSNumber *windowWidth in @[@900,@1040])for(NSNumber *sidebarWidth in @[@190,@330,@190,@260]){
  [shell.window setContentSize:NSMakeSize(windowWidth.doubleValue,780)];[shell.splitController.splitView setPosition:sidebarWidth.doubleValue ofDividerAtIndex:0];[shell.window.contentView layoutSubtreeIfNeeded];
  NSSplitViewItem *sidebar=shell.splitController.splitViewItems.firstObject;
  Check(sidebar.minimumThickness==190 && sidebar.maximumThickness==330 && !sidebar.canCollapse,@"Sidebar limits preserve the approved usable width");
  CGFloat feasible=MIN(sidebarWidth.doubleValue,windowWidth.doubleValue-700);
  Check(fabs(NSWidth(sidebar.viewController.view.frame)-feasible)<2,[NSString stringWithFormat:@"Sidebar width %.1f requested %@, window %@",NSWidth(sidebar.viewController.view.frame),sidebarWidth,windowWidth]);
  Check(NSMinX(shell.settingsSearchField.frame)>=0 && NSMaxX(shell.settingsSearchField.frame)<=NSWidth(sidebar.viewController.view.bounds),@"Search field fits narrow sidebar");
  Check(shell.categoryTable.rowHeight==30 && shell.categoryTable.headerView==nil,@"Sidebar uses compact rows with no table heading");
  NSScrollView *listScroll=shell.categoryTable.enclosingScrollView;NSClipView *listClip=listScroll.contentView;
  Check(NSWidth(shell.categoryTable.frame)<=NSWidth(listClip.bounds)+0.5,[NSString stringWithFormat:@"Sidebar list %.1f fits its %.1f-point column, sidebar %@, window %@",NSWidth(shell.categoryTable.frame),NSWidth(listClip.bounds),sidebarWidth,windowWidth]);
  Check(!listScroll.hasHorizontalScroller && listScroll.horizontalScrollElasticity==NSScrollElasticityNone,@"Sidebar list has no horizontal scroller or horizontal bounce");
  NSRect shifted=listClip.bounds;shifted.origin.x=60;
  Check(fabs([listClip constrainBoundsRect:shifted].origin.x)<0.5,[NSString stringWithFormat:@"Sidebar list cannot be scrolled sideways (%.1f), sidebar %@, window %@",[listClip constrainBoundsRect:shifted].origin.x,sidebarWidth,windowWidth]);
  for(NSInteger row=0;row<shell.categoryTable.numberOfRows;row++){CGFloat height=[shell tableView:shell.categoryTable heightOfRow:row];Check(height==8 || (height>=30 && height<=42),@"Category spacing uses compact one-line or necessary two-line rows");}
 }
 // The otf conversion and its group are named in full on one line, also in the narrowest pane.
 Check([shell selectCategoryIdentifier:TSSettingsCategoryTypesetting],@"Typesetting opens for the otf conversion names");
 for(NSNumber *windowWidth in @[@900,@1040])for(NSNumber *sidebarWidth in @[@330,@190]){
  [shell.window setContentSize:NSMakeSize(windowWidth.doubleValue,780)];[shell.splitController.splitView setPosition:sidebarWidth.doubleValue ofDividerAtIndex:0];[shell.window.contentView layoutSubtreeIfNeeded];
  NSView *typesetting=[shell viewForCategoryIdentifier:TSSettingsCategoryTypesetting];
  NSTextField *otfName=(NSTextField *)Find(Find(typesetting,@"row.catalog.typesetting.9.0"),@"label.catalog-row");
  NSTextField *otfGroup=(NSTextField *)Find(typesetting,@"heading.group.typesetting.9");
  for(NSTextField *label in @[otfName ?: [NSTextField new],otfGroup ?: [NSTextField new]]){
   CGFloat line=[label.cell cellSizeForBounds:NSMakeRect(0,0,CGFLOAT_MAX,CGFLOAT_MAX)].width;
   Check(label.stringValue.length>0 && line<=NSWidth(label.bounds)+0.5,[NSString stringWithFormat:@"otf conversion name fits on one line: %@ %.1f <= %.1f, sidebar %@, window %@",label.stringValue,line,NSWidth(label.bounds),sidebarWidth,windowWidth]);
  }
 }
 [shell.window setContentSize:NSMakeSize(1040,780)];[shell.splitController.splitView setPosition:220 ofDividerAtIndex:0];
 NSMutableArray *visibleText=[NSMutableArray array];
 for(NSString *category in shell.categoryIdentifiers){
  Check([shell selectCategoryIdentifier:category],@"Production delegate permits category navigation");[shell.window.contentView layoutSubtreeIfNeeded];
  NSView *pane=[category isEqual:TSSettingsCategoryKeyboard]?[[shell valueForKey:@"keyboardPane"] view]:[shell viewForCategoryIdentifier:category];
  Check(Find(pane,@"category.header")!=nil,@"Real pane preserves its overview card");
  if([category isEqual:TSSettingsCategoryKeyboard]){
   for(NSString *group in @[@"group.bindings",@"group.completion",@"group.shortcuts"]){NSView *section=Find(pane,group);Check(section!=nil && !section.hidden,@"Real keyboard provider keeps all three sections visible");}
   NSView *shortcuts=Find(pane,@"group.shortcuts");
   Check(Find(shortcuts,@"shortcut.commands")!=nil && Find(shortcuts,@"shortcut.restore-all")!=nil,@"Real menu shortcut table and actions are installed inside the third card");
  }
  for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
   shell.window.appearance=[NSAppearance appearanceNamed:appearance];[shell.window.contentView layoutSubtreeIfNeeded];
   if(argc>2){NSString *directory=@(argv[2]);Save(shell.window.contentView,[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"shell-%@-%@.png",category,appearance]]);Save(pane,[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"full-%@-%@.png",category,appearance]]);}
   Check(!shell.window.visible,@"No test window is ordered");
  }
  CollectSettingsVisibleText(pane,category,visibleText);
  CheckCatalogTextFits(pane,pane,category);
  printf("PANE %s %.1f %.1f\n",category.UTF8String,NSWidth(pane.frame),NSHeight(pane.frame));
  if(argc>2 || [fixture.bundlePath.lastPathComponent isEqual:@"ja.bundle"]){
   NSView *originalParent=pane.superview;NSArray *originalConstraints=[originalParent.constraints filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSLayoutConstraint *c,NSDictionary *bindings){return c.firstItem==pane || c.secondItem==pane;}]];
   [pane removeFromSuperview];NSWindow *comparison=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,570,900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
   NSView *host=comparison.contentView;[host addSubview:pane];pane.translatesAutoresizingMaskIntoConstraints=NO;
   NSArray *geometry=@[[pane.widthAnchor constraintEqualToConstant:570],[pane.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],[pane.topAnchor constraintEqualToAnchor:host.topAnchor]];[NSLayoutConstraint activateConstraints:geometry];
   for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
    comparison.appearance=[NSAppearance appearanceNamed:appearance];[host layoutSubtreeIfNeeded];
    if(argc>2)Save(pane,[@(argv[2]) stringByAppendingPathComponent:[NSString stringWithFormat:@"comparison-%@-%@.png",category,appearance]]);
   }
   printf("COMPARISON %s %.1f %.1f\n",category.UTF8String,NSWidth(pane.frame),NSHeight(pane.frame));
   CheckCatalogTextFits(pane,pane,category);
   if([fixture.bundlePath.lastPathComponent isEqual:@"ja.bundle"]){
    NSDictionary *heights=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[fixture URLForResource:@"SettingsHeightReference" withExtension:@"json"]] options:0 error:NULL];
    double reference=[heights[@"categories"][category][@"height"]doubleValue];
    // A pane with a mockup of its own size (LaTeX Panel): the pane itself against the mockup, and the frame of the
    // category around it against the frame given apart from it (first audit 13).
    double frame=[heights[@"categories"][category][@"frame"]doubleValue];
    NSView *own=[category isEqual:TSSettingsCategoryLaTeXPanel] ? owner.latexPanelPane.view : nil;
    // The pane of LaTeX Panel fills a taller window: its least height is the one against the mockup.
    CGFloat measured=own!=nil ? TSLaTeXPanelPaneController.leastPaneHeight : NSHeight(pane.frame);
    if(own!=nil)Check(NSHeight(own.frame)>=measured-0.5,[NSString stringWithFormat:@"The pane of %@ is at least its least height (%.1f)",category,NSHeight(own.frame)]);
    Check(reference>0 && measured<=reference*[heights[@"maximum_ratio"]doubleValue],[NSString stringWithFormat:@"Content height is within 1.15 of the independent approved mockup (%@ %.1f of %.1f)",category,measured,reference]);
    if(own!=nil)Check(frame>0 && NSHeight(pane.frame)-NSHeight(own.frame)<=frame+0.5,[NSString stringWithFormat:@"The frame of %@ is the one given (%.1f of %.1f)",category,NSHeight(pane.frame)-measured,frame]);
   }

   [NSLayoutConstraint deactivateConstraints:geometry];[pane removeFromSuperview];[originalParent addSubview:pane];[NSLayoutConstraint activateConstraints:originalConstraints];[shell.window.contentView layoutSubtreeIfNeeded];
  }

 }
 NSString *visiblePath=NSProcessInfo.processInfo.environment[@"TS_SETTINGS_VISIBLE_TEXT_PATH"];
 if(visiblePath.length){
  Check([[NSJSONSerialization dataWithJSONObject:visibleText options:NSJSONWritingPrettyPrinted error:NULL] writeToFile:visiblePath atomically:YES],@"Visible wording inventory is written");
 }
 if(argc>2){
  [shell.splitController.splitView setPosition:190 ofDividerAtIndex:0];[shell.window.contentView layoutSubtreeIfNeeded];
  NSUInteger queryIndex=0;
  for(NSString *query in @[@"utf",@"自動",@"Dock",[fixture localizedStringForKey:@"appearance" value:nil table:@"SettingsCategories"]]){
   Check([shell setSettingsSearchQuery:query],@"Audit search query is accepted");
   shell.settingsSearchField.stringValue=query;
   NSMutableArray *items=[NSMutableArray array];for(TSSettingsSearchResult *result in shell.searchResults)[items addObject:@{@"category":result.category,@"target":result.targetIdentifier ?: @"",@"title":result.title}];
   [[NSJSONSerialization dataWithJSONObject:items options:NSJSONWritingPrettyPrinted error:NULL]writeToFile:[@(argv[2]) stringByAppendingPathComponent:[NSString stringWithFormat:@"search-%lu.json",(unsigned long)queryIndex]] atomically:YES];
   for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
    shell.window.appearance=[NSAppearance appearanceNamed:appearance];[shell.window.contentView layoutSubtreeIfNeeded];
    Save(shell.window.contentView,[@(argv[2]) stringByAppendingPathComponent:[NSString stringWithFormat:@"search-%lu-%@.png",(unsigned long)queryIndex,appearance]]);
   }
   queryIndex++;
  }
  NSArray *colorTargets=@[@"settings.L8Q-Ov-EVr",@"settings.Kx3-n3-dsv",@"settings.FoL-zy-obh",@"settings.hCM-4U-XkM"];
  for(NSUInteger index=0;index<colorTargets.count;index++){
   NSString *name=[fixture localizedStringForKey:[NSString stringWithFormat:@"catalog.appearance.2.0.item.%lu",(unsigned long)index] value:nil table:@"SettingsCategories"];
   [shell setSettingsSearchQuery:name];shell.settingsSearchField.stringValue=name;ChooseOwnerResult(shell,colorTargets[index]);
   for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
    shell.window.appearance=[NSAppearance appearanceNamed:appearance];[shell.window.contentView layoutSubtreeIfNeeded];
    Save(shell.window.contentView,[@(argv[2]) stringByAppendingPathComponent:[NSString stringWithFormat:@"color-result-%lu-%@.png",(unsigned long)index,appearance]]);
   }
  }
  [shell setSettingsSearchQuery:@""];
 }
 // Settings › LaTeX Panel over the catalog where TeXShop has it (Contents/Resources/LaTeXPanel): Symbols.42 chosen with its
 // two shapes, and the settings search finding it by a command it came with.
 {
  // What the pane remembers of its choice is put back after, as it was.
  NSDictionary *remembered=[TSIsolatedAppKitDefaults.values copy];
  TSLaTeXPanelPaneController *latex=owner.latexPanelPane;
  Check(TSLaTeXPanelCatalog.sharedCatalog!=nil && latex.store.catalog!=nil,@"LaTeX Panel has the catalog of the application");
  Check([latex showGroup:@"Symbols" button:@"Symbols.42"] && [latex.grid cellOfButton:@"Symbols.42"]!=nil && latex.grid.cells.count==55 && latex.shapeTable.numberOfRows==2,@"LaTeX Panel chooses Symbols.42 of its 55 places and shows its two shapes");
  // The picture of a shape TeXShop comes with is drawn, not its command: Symbols.42 as the asset catalog has \\emptyset.
  {
   TSLaTeXPanelGridCell *cell=[latex.grid cellOfButton:@"Symbols.42"];
   TSLaTeXPanelGridItem *item=cell.item;
   NSImage *picture=item.pictureName.length?[NSImage imageNamed:item.pictureName]:nil;
   NSData *(^draw)(void)=^NSData *{NSBitmapImageRep *rep=[cell bitmapImageRepForCachingDisplayInRect:cell.bounds];[cell cacheDisplayInRect:cell.bounds toBitmapImageRep:rep];return rep.TIFFRepresentation;};
   NSData *drawn=draw();
   [cell setValue:[[TSLaTeXPanelGridItem alloc] initWithIdentifier:item.identifier title:item.title pictureName:nil accessibilityLabel:item.accessibilityLabel changed:item.changed shapeCount:item.shapeCount listedShapeCount:item.listedShapeCount enabled:item.enabled] forKey:@"item"];
   NSData *asText=draw();
   [cell setValue:item forKey:@"item"];
   Check(picture!=nil && drawn.length && ![drawn isEqual:asText],[NSString stringWithFormat:@"LaTeX Panel draws the picture %@ of Symbols.42, not its command %@",item.pictureName,item.title]);
  }
  Check([shell setSettingsSearchQuery:@"varnothing"],@"A search for a command of LaTeX Panel is accepted");
  BOOL found=NO;for(TSSettingsSearchResult *result in shell.searchResults)found|=[result.category isEqual:TSSettingsCategoryLaTeXPanel] && [result.targetIdentifier isEqual:@"latexpanel.button.Symbols.42"];
  Check(found,@"The settings search finds Symbols.42 of LaTeX Panel by \\varnothing");
  // A command two buttons have: two results, each with the name of its group under its title, in the row and in its
  // height alike.
  Check([shell setSettingsSearchQuery:@"circ"],@"A search for \\circ is accepted");
  NSString *latexTitle=[(NSDictionary<NSString *,NSViewController *> *)[shell valueForKey:@"panes"] objectForKey:TSSettingsCategoryLaTeXPanel].title?:@"";
  Check(latexTitle.length>0,@"LaTeX Panel has a name in the sidebar");
  NSDictionary<NSString *,NSString *> *groupsOfButtons=@{@"latexpanel.button.Math.16":@"Math",@"latexpanel.button.Symbols.13":@"Symbols"};
  NSMutableSet<NSString *> *labelled=[NSMutableSet set];
  for(NSUInteger row=0;row<shell.searchResults.count;row++){
   TSSettingsSearchResult *result=shell.searchResults[row];
   NSString *group=groupsOfButtons[result.targetIdentifier];
   if(group==nil)continue;
   NSString *label=[NSString stringWithFormat:@"%@ › %@",latexTitle,[latex.store.catalog titleOfGroup:group language:latex.store.catalog.currentLanguage]];
   NSView *cell=[shell tableView:shell.categoryTable viewForTableColumn:shell.categoryTable.tableColumns.firstObject row:(NSInteger)row];
   BOOL shown=NO;for(NSTextField *field in TSTextFieldsIn(cell))shown|=[field.stringValue isEqual:label];
   CGFloat height=[shell tableView:shell.categoryTable heightOfRow:(NSInteger)row];
   CGFloat expected=[TSSettingsSidebarRow heightForSearchTitle:result.title categoryTitle:label cellWidth:shell.categoryTable.tableColumns.firstObject.width];
   Check(shown && height==expected && [result.context isEqual:[latex.store.catalog titleOfGroup:group language:latex.store.catalog.currentLanguage]],[NSString stringWithFormat:@"The result %@ shows %@ (row %d, height %.1f of %.1f)",result.targetIdentifier,label,shown,height,expected]);
   [labelled addObject:result.targetIdentifier];
  }
  Check(labelled.count==2,[NSString stringWithFormat:@"\\circ finds Math.16 and Symbols.13 as two results %@",labelled]);
  [shell setSettingsSearchQuery:@""];
  // The tabs of the sheet show their labels whole and stay left of the search field, which is wide enough to use.
  {
   TSLaTeXPanelIconPicker *picker=latex.iconPicker;
   [picker prepareWithIcon:nil command:@"\\alpha "];
   NSSegmentedControl *kind=picker.kindControl; NSSearchField *search=picker.searchField;
   CGFloat labels=0; for(NSInteger s=0;s<kind.segmentCount;s++)labels+=[[kind labelForSegment:s] sizeWithAttributes:@{NSFontAttributeName:kind.font}].width+16;
   Check(NSMaxX(kind.frame)+8<=NSMinX(search.frame) && NSWidth(kind.frame)>=labels && NSWidth(search.frame)>=200 && NSMaxX(search.frame)<=NSWidth(picker.panel.contentView.bounds)-16,
    [NSString stringWithFormat:@"The sheet of icons: tabs %@ and the search field %@ do not overlap, and the tabs fit their labels (%.0f)",NSStringFromRect(kind.frame),NSStringFromRect(search.frame),labels]);
  }
  // Pictures of the pane as it is used (with an output folder only): a button TeXShop comes with, a custom button with
  // its tokens, the search, the sheet of icons (both kinds) and the test document after Test, in both appearances.
  if(argc>2){
   NSString *directory=@(argv[2]);
   latex.alertPresenter=^(NSAlert *alert,void (^completion)(NSModalResponse)){completion(NSAlertSecondButtonReturn);};
   latex.iconSheetPresenter=^(TSLaTeXPanelIconPicker *picker){[picker cancel:nil];};
   // In the window of Settings, as it is shown: the category chosen and laid out first, so the pictures are drawn by
   // the window they are in (first audit: taken out of a window, they came out upside down).
   Check([shell selectCategoryIdentifier:TSSettingsCategoryLaTeXPanel],@"Settings › LaTeX Panel chosen before its pictures");
   [shell.window.contentView layoutSubtreeIfNeeded];
   NSView *view=latex.view;
   Check(view.window==shell.window,@"the pane is in the window of Settings when its pictures are taken");
   void (^save)(NSView *,NSString *)=^(NSView *what,NSString *name){
    for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
     shell.window.appearance=[NSAppearance appearanceNamed:appearance];what.appearance=[NSAppearance appearanceNamed:appearance];
     [shell.window.contentView layoutSubtreeIfNeeded];[what.window.contentView layoutSubtreeIfNeeded];
     Save(what,[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"latexpanel-%@-%@.png",name,[appearance isEqual:NSAppearanceNameAqua]?@"light":@"dark"]]);
    }
    what.appearance=nil;
   };
   [latex showGroup:@"Symbols" button:@"Symbols.42"];
   save(view,@"1-builtin");
   [latex showGroup:@"Customized" button:nil];
   [latex addButtonAtTag:20];
   [latex typeCommand:@"\\frac{#SEL#}{#INS#}•"];
   [latex addButtonAtTag:21];
   [latex typeCommand:@"\\mathbb{#SEL#}"];
   [latex typeTitle:@"ℝ"];
   [latex showGroup:@"Customized" button:[latex.store placedButtonOfTag:20 inGroup:@"Customized"].identifier];
   save(view,@"2-custom");
   [latex showGroup:@"Math" button:@"Math.0"];
   [latex setSearchText:@"frac"];
   save(view,@"3-search");
   [latex setSearchText:@""];
   [latex showGroup:@"Greek" button:nil];
   [latex selectButton:[latex.store buttonOfTag:0 inGroup:@"Greek"].identifier];
   TSLaTeXPanelIconPicker *picker=latex.iconPicker;
   [picker prepareWithIcon:nil command:@"\\alpha "];
   save(picker.panel.contentView,@"4-icons-latex");
   [picker showKind:TSLaTeXPanelIconKindSymbols];
   [picker setFilter:@"arrow"];
   save(picker.panel.contentView,@"5-icons-symbols");
   [picker setFilter:@""];
   [latex showGroup:@"Customized" button:[latex.store placedButtonOfTag:20 inGroup:@"Customized"].identifier];
   // A double-click on a row of the shapes tries the shape, as Test does.
   Check(latex.shapeTable.target==latex && latex.shapeTable.doubleAction==NSSelectorFromString(@"testClickedShape:") && [latex respondsToSelector:latex.shapeTable.doubleAction],@"A double-click on a shape's row runs Test");
   [latex testShape:nil];
   save(view,@"6-test");
   [latex.testDocument resetText];
  }
  TSIsolatedAppKitDefaults.values=[remembered mutableCopy];
  [latex.store takeInStoredValue];
 }
 {
  // The paper of light pages has its own heading, in the Background column right above the
  // Preview color well; the window opacity beside it has none. Its text is shown whole.
  [shell selectCategoryIdentifier:TSSettingsCategoryAppearance];
  NSView *themes=[shell viewForCategoryIdentifier:TSSettingsCategoryAppearance];
  NSGridView *table=(NSGridView *)Find(themes,@"settings.color-table");
  NSTextField *heading=(NSTextField *)Find(themes,@"heading.catalog.appearance.2.0.item.3.heading.1");
  NSView *paper=Find(themes,@"settings.hCM-4U-XkM");
  Check([table isKindOfClass:NSGridView.class] && [heading isKindOfClass:NSTextField.class] && paper!=nil,@"Themes shows the Light Pages heading in the color table");
  NSInteger headingRow=-1,headingColumn=-1,paperRow=-1,paperColumn=-1;
  for(NSInteger r=0;r<table.numberOfRows;r++)for(NSInteger c=0;c<table.numberOfColumns;c++){
   NSView *content=[table cellAtColumnIndex:c rowIndex:r].contentView;
   if(content==heading){headingRow=r;headingColumn=c;}
   if(content==paper || [paper isDescendantOf:content]){paperRow=r;paperColumn=c;}
  }
  Check(headingColumn==2 && paperColumn==2 && headingRow+1==paperRow,[NSString stringWithFormat:@"Light Pages heads the Preview color well: heading %ld/%ld, well %ld/%ld",(long)headingRow,(long)headingColumn,(long)paperRow,(long)paperColumn]);
  for(NSInteger c=0;c<table.numberOfColumns;c++)if(c!=2 && headingRow>=0){
   NSView *content=[table cellAtColumnIndex:c rowIndex:headingRow].contentView;
   Check(content==nil || content==NSGridCell.emptyContentView || content.subviews.count==0 && ![content isKindOfClass:NSControl.class],@"Only the Preview color has a heading");
  }
  Check([heading.stringValue isEqual:[fixture localizedStringForKey:@"catalog.appearance.2.0.item.3.heading.1" value:nil table:@"SettingsCategories"]] && heading.stringValue.length && ![heading.stringValue isEqual:@"catalog.appearance.2.0.item.3.heading.1"],@"Light Pages heading is localized");
  for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
   shell.window.appearance=[NSAppearance appearanceNamed:appearance];[shell.window.contentView layoutSubtreeIfNeeded];
   Check(!heading.hiddenOrHasHiddenAncestor && NSHeight(heading.frame)>0 && heading.cell.cellSize.width<=NSWidth(heading.frame)+1,[NSString stringWithFormat:@"Light Pages heading fits: %@ %.1f <= %.1f",heading.stringValue,heading.cell.cellSize.width,NSWidth(heading.frame)]);
   NSRect inTable=[heading convertRect:heading.bounds toView:table];
   Check(NSContainsRect(NSInsetRect(table.bounds,-1,-1),inTable) && NSMaxX([table convertRect:table.bounds toView:themes])<=NSWidth(themes.bounds)+1,@"Light Pages heading stays inside the color table and the pane");
   if(argc>2)Save(themes,[@(argv[2]) stringByAppendingPathComponent:[NSString stringWithFormat:@"themes-light-pages-%@.png",appearance]]);
  }
 }
 {
  // The theme colors stand in three columns that line up from group to group, in the
  // narrowest window too. Every name is shown whole and stays in its card; only the last
  // name of a group may run on into the empty columns after it.
  [shell selectCategoryIdentifier:TSSettingsCategoryAppearance];
  NSView *themes=[shell viewForCategoryIdentifier:TSSettingsCategoryAppearance];
  NSSize original=[shell.window contentRectForFrameRect:shell.window.frame].size;
  NSArray *groups=@[@"3",@"4",@"5",@"6",@"7",@"8",@"11",@"9"];
  for(NSNumber *width in @[@900,@1040])for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
   [shell.window setContentSize:NSMakeSize(width.doubleValue,original.height)];shell.window.appearance=[NSAppearance appearanceNamed:appearance];
   [shell.window.contentView layoutSubtreeIfNeeded];[themes layoutSubtreeIfNeeded];
   CGFloat columnX[3]={-1,-1,-1};NSUInteger columnsUsed=0;
   for(NSString *group in groups){
    NSView *row=Find(themes,[NSString stringWithFormat:@"row.catalog.appearance.%@.0",group]);NSGridView *grid=nil;
    for(NSView *child in row.subviews)if([child isKindOfClass:NSGridView.class])grid=(NSGridView *)child;
    Check(grid!=nil && grid.numberOfColumns==3,[NSString stringWithFormat:@"Theme colors of group %@ stand in three columns",group]);
    NSMutableArray<NSView *> *items=[NSMutableArray array];NSMutableArray<NSNumber *> *places=[NSMutableArray array];
    for(NSInteger r=0;r<grid.numberOfRows;r++)for(NSInteger c=0;c<3;c++){
     NSView *content=[grid cellAtColumnIndex:c rowIndex:r].contentView;
     if(content==nil || content==NSGridCell.emptyContentView || !content.subviews.count || [items indexOfObjectIdenticalTo:content]!=NSNotFound)continue;
     [items addObject:content];[places addObject:@(r*3+c)];
    }
    // The cells after the last name are merged into its cell.
    NSUInteger lastPlace=places.lastObject.unsignedIntegerValue;
    for(NSUInteger c=lastPlace%3+1;c<3;c++)Check([grid cellAtColumnIndex:c rowIndex:lastPlace/3].contentView==items.lastObject,[NSString stringWithFormat:@"The last color of group %@ may use the empty columns after it",group]);
    // A missing key comes back as the marker, not as the key itself.
    NSUInteger count=0;while(![[fixture localizedStringForKey:[NSString stringWithFormat:@"catalog.appearance.%@.0.item.%lu",group,(unsigned long)count] value:@"\u2400" table:@"SettingsCategories"] isEqual:@"\u2400"] && count<20)count++;
    Check(items.count==count && count>0,[NSString stringWithFormat:@"Group %@ shows its %lu colors (%lu)",group,(unsigned long)count,(unsigned long)items.count]);
    NSRect card=NSInsetRect([row convertRect:row.bounds toView:themes],12,0);
    for(NSUInteger i=0;i<items.count;i++){
     Check(places[i].unsignedIntegerValue==i,[NSString stringWithFormat:@"Group %@ fills its rows from the left without gaps",group]);
     // A color with a system color switch has its well and name in a row above the switch.
     NSColorWell *well=nil;NSTextField *label=nil;NSButton *box=nil;
     for(NSView *part in items[i].subviews){if([part isKindOfClass:NSColorWell.class])well=(NSColorWell *)part;else if([part isKindOfClass:NSTextField.class])label=(NSTextField *)part;else if([part isKindOfClass:NSButton.class])box=(NSButton *)part;
      else for(NSView *inner in part.subviews){if([inner isKindOfClass:NSColorWell.class])well=(NSColorWell *)inner;else if([inner isKindOfClass:NSTextField.class])label=(NSTextField *)inner;}}
     Check(well!=nil && label!=nil,@"Each theme color has its well and its name");
     // The Source group shows the cursor, the selection, the current line and the flash (the selection was added later).
     NSUInteger key=[group isEqual:@"3"]?((NSUInteger[]){0,3,2,1})[i]:i;
     NSString *expected=[fixture localizedStringForKey:[NSString stringWithFormat:@"catalog.appearance.%@.0.item.%lu",group,(unsigned long)key] value:nil table:@"SettingsCategories"];
     BOOL switched=[group isEqual:@"3"] && i<2;
     Check(switched==(box!=nil),[NSString stringWithFormat:@"The cursor and the selection, and only they, have a system color switch: %@",expected]);
     if(box!=nil){
      NSString *title=[fixture localizedStringForKey:@"catalog.appearance.3.0.switch" value:nil table:@"SettingsCategories"];
      NSRect boxFrame=[box convertRect:box.bounds toView:themes],wellFrame=[well convertRect:well.bounds toView:themes];
      Check([box.title isEqual:title] && box.controlSize==NSControlSizeSmall && box.font.pointSize==NSFont.smallSystemFontSize,[NSString stringWithFormat:@"The switch of %@ is a small check box %@",expected,box.title]);
      Check(fabs(NSMinX(boxFrame)-NSMinX(wellFrame))<0.5 && (themes.isFlipped?NSMinY(boxFrame)>=NSMaxY(wellFrame):NSMaxY(boxFrame)<=NSMinY(wellFrame)),[NSString stringWithFormat:@"The switch of %@ stands under its well, at its left edge",expected]);
      Check(box.cell.cellSize.width<=NSWidth(box.frame)+1 && NSMaxX(boxFrame)<=NSMinX(wellFrame)+196+0.5,[NSString stringWithFormat:@"The switch of %@ fits its column at width %@: %.1f",expected,width,box.cell.cellSize.width]);
      Check(items[i].isAccessibilityElement && [items[i].accessibilityRole isEqual:NSAccessibilityGroupRole] && [items[i].accessibilityLabel isEqual:expected],[NSString stringWithFormat:@"The switch of %@ is in a group named after its color",expected]);
     }
     Check([label.stringValue isEqual:expected],[NSString stringWithFormat:@"Theme color %@ is named %@",label.stringValue,expected]);
     NSUInteger column=i%3;CGFloat x=NSMinX([well convertRect:well.bounds toView:themes]);
     if(columnX[column]<0){columnX[column]=x;columnsUsed=MAX(columnsUsed,column+1);}
     Check(fabs(x-columnX[column])<0.5,[NSString stringWithFormat:@"Theme colors line up in column %lu at width %@: %.1f vs %.1f (group %@)",(unsigned long)column,width,x,columnX[column],group]);
     NSRect name=[label convertRect:label.bounds toView:themes];
     Check(label.cell.cellSize.width<=NSWidth(label.frame)+1,[NSString stringWithFormat:@"Theme color name fits at width %@: %@ %.1f <= %.1f",width,label.stringValue,label.cell.cellSize.width,NSWidth(label.frame)]);
     Check(NSMaxX(name)<=NSMaxX(card)+1,[NSString stringWithFormat:@"Theme color name stays in its card at width %@: %@",width,label.stringValue]);
     CGFloat columnEnd=column<2?columnX[column+1]-12:NSMaxX(card);
     if(i+1<items.count && column<2 && columnX[column+1]>=0)Check(NSMaxX(name)<=columnEnd,[NSString stringWithFormat:@"Theme color name ends before the next column at width %@: %@",width,label.stringValue]);
    }
   }
   // Thirds of the width fall between pixels: the two spaces may differ by the half point of rounding.
   Check(columnsUsed==3 && columnX[1]-columnX[0]>=196 && fabs((columnX[2]-columnX[1])-(columnX[1]-columnX[0]))<=0.5+0.01,[NSString stringWithFormat:@"Theme color columns are evenly spaced at width %@: %.2f %.2f %.2f",width,columnX[0],columnX[1],columnX[2]]);
   NSView *firstRow=Find(themes,@"row.catalog.appearance.3.0");NSGridView *firstGrid=nil;for(NSView *child in firstRow.subviews)if([child isKindOfClass:NSGridView.class])firstGrid=(NSGridView *)child;
   NSRect firstCard=NSInsetRect([firstRow convertRect:firstRow.bounds toView:themes],12,0),firstFrame=[firstGrid convertRect:firstGrid.bounds toView:themes];
   Check(fabs(NSMaxX(firstFrame)-NSMaxX(firstCard))<1,[NSString stringWithFormat:@"Theme color columns share the width of the card at width %@",width]);
   if(argc>2)Save(themes,[@(argv[2]) stringByAppendingPathComponent:[NSString stringWithFormat:@"themes-colors-%@-%@.png",width,appearance]]);
  }
  NSString *preview=[fixture localizedStringForKey:@"preview" value:nil table:@"SettingsCategories"];
  for(NSUInteger i=0;i<2;i++){NSString *name=[fixture localizedStringForKey:[NSString stringWithFormat:@"catalog.appearance.8.0.item.%lu",(unsigned long)i] value:nil table:@"SettingsCategories"];
   Check(name.length && ![name containsString:@"SyncTeX"] && (i || [name isEqual:preview]),[NSString stringWithFormat:@"The SyncTeX colors are named after their windows: %@",name]);}
  [shell.window setContentSize:original];[shell.window.contentView layoutSubtreeIfNeeded];
 }
 {
  // The XML tags of the tag list stand in the same three even columns as the theme colors,
  // and the last tag may use the empty columns after it. The columns share the width of the
  // card, so a wider window spreads them.
  CGFloat xmlSpacing=0;
  [shell selectCategoryIdentifier:TSSettingsCategoryEditor];
  NSView *editor=[shell viewForCategoryIdentifier:TSSettingsCategoryEditor];
  NSSize original=[shell.window contentRectForFrameRect:shell.window.frame].size;
  NSArray *tags=@[@"settings.Fww-AH-Uix",@"settings.J9Y-VM-xKk",@"settings.leH-sT-cbJ",@"settings.ct9-Gf-9nT",@"settings.ZIN-eZ-jRd",@"settings.pUb-HQ-m1i",@"settings.dNI-hB-T5a",@"settings.Ejc-g3-EPJ",@"settings.3T5-e8-Mcd",@"settings.F6b-YV-mvL",@"settings.9KW-ea-Zni"];
  for(NSNumber *width in @[@900,@1040])for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
   [shell.window setContentSize:NSMakeSize(width.doubleValue,original.height)];shell.window.appearance=[NSAppearance appearanceNamed:appearance];
   [shell.window.contentView layoutSubtreeIfNeeded];[editor layoutSubtreeIfNeeded];
   NSView *row=Find(editor,@"row.catalog.editor.8.0");NSGridView *grid=nil;
   for(NSView *child in row.subviews)if([child isKindOfClass:NSGridView.class])grid=(NSGridView *)child;
   Check(grid!=nil && grid.numberOfColumns==3 && grid.numberOfRows==4,@"The XML tags stand in three columns");
   CGFloat columnX[3]={-1,-1,-1};NSRect card=NSInsetRect([row convertRect:row.bounds toView:editor],12,0);
   for(NSUInteger i=0;i<tags.count;i++){
    NSButton *box=(NSButton *)Find(editor,tags[i]);
    Check([box isKindOfClass:NSButton.class] && [grid cellAtColumnIndex:i%3 rowIndex:i/3].contentView==box,[NSString stringWithFormat:@"XML tag %lu fills its place from the left",(unsigned long)i]);
    CGFloat x=NSMinX([box convertRect:box.bounds toView:editor]);
    if(columnX[i%3]<0)columnX[i%3]=x;
    Check(fabs(x-columnX[i%3])<0.5,[NSString stringWithFormat:@"XML tags line up in column %lu at width %@",(unsigned long)(i%3),width]);
    Check(box.cell.cellSize.width<=NSWidth(box.frame)+1 && NSMaxX([box convertRect:box.bounds toView:editor])<=NSMaxX(card)+1,[NSString stringWithFormat:@"XML tag %@ is shown whole in its card at width %@",box.title,width]);
   }
   Check([grid cellAtColumnIndex:2 rowIndex:3].contentView==Find(editor,tags.lastObject),@"The last XML tag may use the empty column after it");
   Check(columnX[1]-columnX[0]>=216 && fabs((columnX[2]-columnX[1])-(columnX[1]-columnX[0]))<=0.5+0.01,[NSString stringWithFormat:@"XML tag columns are evenly spaced like the theme colors: %.1f %.1f %.1f",columnX[0],columnX[1],columnX[2]]);
   NSRect gridFrame=[grid convertRect:grid.bounds toView:editor];
   Check(fabs(NSMaxX(gridFrame)-NSMaxX(card))<1 && fabs((columnX[1]-columnX[0])-(NSWidth(gridFrame)+grid.columnSpacing)/3)<1,[NSString stringWithFormat:@"XML tag columns share the width of the card at width %@: grid %.1f–%.1f, card ends %.1f, columns %.1f %.1f",width,NSMinX(gridFrame),NSMaxX(gridFrame),NSMaxX(card),columnX[0],columnX[1]]);
   if(width.doubleValue>900)Check(columnX[1]-columnX[0]>xmlSpacing+10,[NSString stringWithFormat:@"XML tag columns spread in a wider window: %.1f after %.1f",columnX[1]-columnX[0],xmlSpacing]);
   else xmlSpacing=columnX[1]-columnX[0];
   if(argc>2)Save(editor,[@(argv[2]) stringByAppendingPathComponent:[NSString stringWithFormat:@"editor-xml-tags-%@-%@.png",width,appearance]]);
  }
  [shell.window setContentSize:original];[shell.window.contentView layoutSubtreeIfNeeded];
 }
 NSMutableDictionary *current=[[TSIsolatedAppKitDefaults dictionaryRepresentation]mutableCopy];[current removeObjectForKey:TSSettingsSelectedCategoryKey];NSMutableDictionary *before=[saved mutableCopy];[before removeObjectForKey:TSSettingsSelectedCategoryKey];
 // AppKit records NSVisualBidiSelectionEnabled once text is set in a text view (the fields of LaTeX Panel); not a setting of TeXShop.
 [current removeObjectForKey:@"NSVisualBidiSelectionEnabled"];[before removeObjectForKey:@"NSVisualBidiSelectionEnabled"];Check([TSSettingsWithoutColumnWidths(current) isEqual:TSSettingsWithoutColumnWidths(before)],@"Opening and navigating changes only remembered category");
 [shell selectCategoryIdentifier:TSSettingsCategoryDocuments];
 id windowManager=[NSClassFromString(@"TSWindowManager") performSelector:@selector(sharedInstance)];
 NSWindow *sourceWindow=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,200,200) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
 sourceWindow.releasedWhenClosed=NO;
 [windowManager setValue:sourceWindow forKey:@"activeTextWindow"];
 NSPopUpButton *encoding=[owner valueForKey:@"defaultEncodeMatrix"];
 [encoding selectItemWithTag:NSMacOSRomanStringEncoding];[owner encodingChanged:encoding];
 Check(!Find(Find([shell viewForCategoryIdentifier:TSSettingsCategoryDocuments],@"row.catalog.documents.0.0"),@"settings.change-note").hidden,@"Real encoding action shows an inline note with an open source");
 SaveNote(shell,Find([shell viewForCategoryIdentifier:TSSettingsCategoryDocuments],@"row.catalog.documents.0.0"),argc>2?@(argv[2]):nil,@"encoding");
 [windowManager setValue:nil forKey:@"activeTextWindow"];
 TSDockIconController *dock=[TSDockIconController sharedController];
 [dock installInPreferencesPane:[shell viewForCategoryIdentifier:TSSettingsCategoryAppearance]];
 Check([[dock valueForKey:@"buttons"] count]==0,@"Themes has no Dock group");
 testPreparedIcons=[NSMutableSet set];
 Method iconForFile=class_getInstanceMethod(NSWorkspace.class,@selector(iconForFile:));realIconForFile=method_setImplementation(iconForFile,(IMP)RecordedIconForFile);
 [dock installInPreferencesPane:[shell viewForCategoryIdentifier:TSSettingsCategoryGeneral]];
 NSSet *colorFiles=[NSSet setWithArray:[TSDockIconColors() subarrayWithRange:NSMakeRange(1,TSDockIconColors().count-1)]];
 BOOL prepared=NO;
 for(NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:10];!prepared && limit.timeIntervalSinceNow>0;){
  @synchronized(testPreparedIcons){prepared=[colorFiles isSubsetOfSet:testPreparedIcons];}
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
 }
 Check(prepared,@"The colors of the menu are drawn before it opens, outside the main thread");
 method_setImplementation(iconForFile,realIconForFile);
 NSArray<NSButton *> *dockButtons=[dock valueForKey:@"buttons"];Check(dockButtons.count==6,@"General installs exactly six Dock choices once");
 if(argc>2){[shell selectCategoryIdentifier:TSSettingsCategoryGeneral];Save([shell viewForCategoryIdentifier:TSSettingsCategoryGeneral],[@(argv[2]) stringByAppendingPathComponent:@"general-with-dock.png"]);}
 NSArray *expectedDockYears=@[@"2000–2001",@"2001–2013",@"2013–2014",@"2014–2026",@"2026",@"2026–"];
 NSArray *expectedDockNames=@[@"Original",@"Classic Triangle",@"Retina Triangle",@"Classic Circle",@"White Frame",@"Current (Default)"];
 NSArray *expectedDockVersions=@[@"Before 1.0",@"1.0–3.13",@"3.14–3.38",@"3.39–5.58",@"6.00–6.01",@"6.02–"];
 for(NSUInteger index=0;index<dockButtons.count;index++){
  NSString *dockName=[fixture localizedStringForKey:expectedDockNames[index] value:nil table:@"SettingsDock"],*dockVersion=[fixture localizedStringForKey:expectedDockVersions[index] value:nil table:@"SettingsDock"];
  Check([dockButtons[index].accessibilityLabel isEqual:dockName] && [dockButtons[index].toolTip containsString:dockName] && [dockButtons[index].toolTip containsString:dockVersion],@"Each Dock choice has its own name and versions");
  NSView *option=dockButtons[index];while(option!=nil && ![option isKindOfClass:NSStackView.class])option=option.superview;
  NSTextField *caption=(NSTextField *)Find(option,@"dock.years");
  Check(option.subviews.count==2 && dockButtons[index].accessibilityLabel.length>0 && [caption.stringValue isEqual:expectedDockYears[index]],@"Dock options have an accessible image and the approved year-only caption");
  Check(TSDockIconImage(fixture,TSDockIconNames()[index])!=nil,@"Dock artwork exists");[dockButtons[index]performClick:nil];
  Check([[TSIsolatedAppKitDefaults stringForKey:TSDockIconKey]isEqual:TSDockIconNames()[index]],@"Actual Dock action saves only in memory");
  Check((testDockTile.contentView!=nil)==(index!=5)&&[testDockTile.badgeLabel isEqual:@"7"],@"Actual Dock drawing preserves the badge on the isolated tile");
  [sourceWindow close];Check([[dock valueForKey:@"selection"]isEqual:TSDockIconNames()[index]],@"Closing a document window preserves the running Dock selection");
  TSDockIconController *fresh=[[TSDockIconController alloc]initWithBundle:fixture defaults:TSIsolatedAppKitDefaults];[fresh restoreSavedIcon];
  Check([[fresh valueForKey:@"selection"]isEqual:TSDockIconNames()[index]],@"A new controller restores the saved choice");
 }
 [TSIsolatedAppKitDefaults setObject:@"invalid" forKey:TSDockIconKey];[dock restoreSavedIcon];Check(testDockTile.contentView==nil,@"Unknown Dock selection falls back to the standard icon");
 // The colors of the current icon, chosen from the menu to its right.
 {
  NSButton *current=dockButtons[5],*arrow=(NSButton *)Find(current.superview,@"dock.color");
  Check(arrow!=nil && arrow.action==@selector(showColors:) && [arrow.accessibilityLabel isEqual:[fixture localizedStringForKey:@"Icon Color" value:nil table:@"SettingsDock"]],@"The current icon has a menu of colors");
  {
   NSView *choices=Find([shell viewForCategoryIdentifier:TSSettingsCategoryGeneral],@"DockIconChoices");[choices.window layoutIfNeeded];[choices layoutSubtreeIfNeeded];
   NSRect (^place)(NSView *)=^(NSView *view){return [view convertRect:view.bounds toView:choices];};
   NSRect icon=place(current),button=place(arrow);
   Check(NSMinX(button)>=NSMaxX(icon) && NSMinX(button)-NSMaxX(icon)<=4 && fabs(NSMidY(button)-NSMidY(icon))<=1,@"The menu of colors is to the right of the icon");
   Check(fabs(NSWidth(button)-18)<=1 && fabs(NSHeight(button)-NSWidth(button))<0.1 && NSMaxX(button)<=NSMaxX(choices.bounds),@"The button of the colors is round and fits in Settings");
   CGFloat step=NSMidX(place(dockButtons[1]))-NSMidX(place(dockButtons[0]));
   for(NSUInteger index=1;index<dockButtons.count;index++)Check(fabs(NSMidX(place(dockButtons[index]))-NSMidX(place(dockButtons[index-1]))-step)<=1 && fabs(NSMidY(place(dockButtons[index]))-NSMidY(icon))<=1,@"The Dock choices stay evenly spaced");
   NSColor *(^background)(NSAppearanceName)=^(NSAppearanceName name){
    NSAppearance *before=arrow.appearance;arrow.appearance=[NSAppearance appearanceNamed:name];
    NSBitmapImageRep *drawn=[arrow bitmapImageRepForCachingDisplayInRect:arrow.bounds];[arrow cacheDisplayInRect:arrow.bounds toBitmapImageRep:drawn];arrow.appearance=before;
    return [[drawn colorAtX:drawn.pixelsWide/2 y:drawn.pixelsHigh/9] colorUsingColorSpace:NSColorSpace.genericGrayColorSpace];
   };
   NSColor *light=background(NSAppearanceNameAqua),*dark=background(NSAppearanceNameDarkAqua);
   Check(light.alphaComponent>0.05 && dark.alphaComponent>0.05 && light.whiteComponent<0.3 && dark.whiteComponent>0.7,@"The background of the button follows the appearance");
  }
  for(NSUInteger index=0;index<5;index++)Check(Find(dockButtons[index].superview,@"dock.color")==nil,@"Earlier icons have no colors");
  NSImage *(^picture)(void)=^{return dockButtons[5].image;};
  NSData *standard=[picture() TIFFRepresentation];
  NSArray<NSString *> *colorKeys=@[@"Gray-Green (Default)",@"Gold",@"Copper",@"Rose",@"Oxblood",@"Plum",@"Ink Blue",@"Chalkboard"];
  NSMenu *(^colorMenu)(void)=^{return (NSMenu *)[dock performSelector:@selector(colorMenu)];};
  Check(colorMenu().numberOfItems==(NSInteger)colorKeys.count && colorMenu().itemArray[0].state==NSControlStateValueOn,@"The menu offers every color and marks the standard one");
  {
   Method icon=class_getInstanceMethod(NSWorkspace.class,@selector(iconForFile:));IMP original=method_setImplementation(icon,(IMP)IconOfItsOwnForFile);
   NSMutableSet *pictures=[NSMutableSet set];
   for(NSUInteger index=0;index<colorKeys.count;index++){
    NSMenuItem *item=colorMenu().itemArray[index];NSData *(^pixels)(NSImage *)=^(NSImage *image){return [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation].TIFFRepresentation;};
    NSImage *sample=[item.image copy];sample.size=picture().size;[pictures addObject:pixels(sample)];
    [NSApp sendAction:item.action to:item.target from:item];
    Check([pixels(picture()) isEqual:pixels(sample)],@"The button shows the chosen color");
    Check(index==0 || [testIconFile.lastPathComponent.stringByDeletingPathExtension isEqual:TSDockIconColors()[index]],@"The Dock shows the chosen color");
   }
   Check(pictures.count==colorKeys.count,@"The pictures of the colors differ");
   method_setImplementation(icon,original);
  }
  for(NSUInteger index=0;index<colorKeys.count;index++){
   NSMenuItem *item=colorMenu().itemArray[index];
   NSString *title=[fixture localizedStringForKey:colorKeys[index] value:nil table:@"SettingsDock"];
   Check([item.title isEqual:title] && item.image.representations.count>0,@"Each color has its name and picture");
   [dockButtons[3] performClick:nil];
   Check(colorMenu().itemArray[index].state==NSControlStateValueOff,@"No color is marked while an earlier icon is shown");
   [NSApp sendAction:item.action to:item.target from:item];
   Check([[TSIsolatedAppKitDefaults stringForKey:TSDockIconKey]isEqual:@"current"] && [[TSIsolatedAppKitDefaults stringForKey:TSDockIconColorKey]isEqual:TSDockIconColors()[index]],@"Choosing a color shows the current icon in it and saves both");
   Check((testDockTile.contentView!=nil)==(index!=0) && [testDockTile.badgeLabel isEqual:@"7"],@"A color is drawn in the Dock; the standard one is left to macOS");
   NSBitmapImageRep *drawnIcon=(NSBitmapImageRep *)((NSImageView *)testDockTile.contentView).image.representations.firstObject;
   Check(index==0 || ([drawnIcon isKindOfClass:NSBitmapImageRep.class] && [drawnIcon colorAtX:drawnIcon.pixelsWide/2 y:drawnIcon.pixelsHigh/5].alphaComponent>0.5),@"The Dock gets a finished picture, not an icon still being made");
   if(index!=0){
    NSString *file=[fixture pathForResource:TSDockIconColors()[index] ofType:@"app" inDirectory:@"DockIconColors"];
    NSBitmapImageRep *expected=(NSBitmapImageRep *)TSDockIconOfFile(file ?: @"",512).representations.firstObject;
    Check(file!=nil && [[drawnIcon TIFFRepresentation] isEqual:[expected TIFFRepresentation]],@"The Dock shows the chosen color");
   }
   Check([dock valueForKey:@"activationObserver"]!=nil,@"The icon in Settings follows the icon style in every color");
   Check(dockButtons[5].state==NSControlStateValueOn && (index!=0 || [[picture() TIFFRepresentation]isEqual:standard]),@"The standard color is shown again");
   Check([dockButtons[5].toolTip hasPrefix:index?title:[fixture localizedStringForKey:@"Current (Default)" value:nil table:@"SettingsDock"]],@"The button names the chosen color");
   for(NSMenuItem *other in colorMenu().itemArray)Check((other.state==NSControlStateValueOn)==(other.tag==(NSInteger)index),@"Exactly the chosen color is marked");
  }
  // The color stays chosen while an earlier icon is shown, and a new application or style draws it again.
  {
   Method icon=class_getInstanceMethod(NSWorkspace.class,@selector(iconForFile:));IMP original=method_getImplementation(icon);
   testIconStyle=NSColor.redColor;method_setImplementation(icon,(IMP)StyledIconForFile);
   [dockButtons[3] performClick:nil];
   NSView *earlier=testDockTile.contentView;
   Check(ShowsIconStyle(picture()),@"The icon in Settings is drawn in the icon style");
   testIconStyle=NSColor.blueColor;
   [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification object:NSWorkspace.sharedWorkspace];
   [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
   Check(ShowsIconStyle(picture()),@"The icon in Settings follows the icon style while an earlier icon is chosen");
   Check(testDockTile.contentView==earlier,@"An earlier icon in the Dock is not drawn again");
   for(NSMenuItem *item in colorMenu().itemArray)Check(item.tag==0 || ShowsIconStyle(item.image),@"The colors in the menu follow the icon style");
   NSString *application=[fixture pathForResource:@"gold" ofType:@"app" inDirectory:@"DockIconColors"];
   Check(ShowsIconStyle(TSDockIconColorSample([NSBundle bundleWithPath:application],@"gray-green")) && [testIconFile.stringByResolvingSymlinksInPath isEqual:application.stringByResolvingSymlinksInPath],@"The standard color is the icon of TeXShop itself");
   method_setImplementation(icon,original);
   @autoreleasepool{TSDockIconController *closed=[[TSDockIconController alloc]initWithBundle:fixture defaults:TSIsolatedAppKitDefaults];[closed restoreSavedIcon];Check([closed valueForKey:@"activationObserver"]==nil,@"An earlier icon does not follow the icon style before Settings is opened");}
  }
  // Where macOS shows the colors alike, it draws the icon in the Dock itself.
  {
   Method icon=class_getInstanceMethod(NSWorkspace.class,@selector(iconForFile:));IMP original=method_getImplementation(icon);
   NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString],*resources=[folder stringByAppendingPathComponent:@"Probe.app/Contents/Resources"];
   NSString *colors=[fixture.resourcePath stringByAppendingPathComponent:@"DockIconColors"];
   Check([NSFileManager.defaultManager createDirectoryAtPath:resources withIntermediateDirectories:YES attributes:nil error:NULL] && [NSFileManager.defaultManager createSymbolicLinkAtPath:[resources stringByAppendingPathComponent:@"DockIconColors"] withDestinationPath:colors.stringByResolvingSymlinksInPath error:NULL],@"The test application is made");
   NSBundle *application=[NSBundle bundleWithPath:[folder stringByAppendingPathComponent:@"Probe.app"]];
   Check(TSDockIconColorPath(application,@"gold")!=nil,@"The test application has the colors");
   method_setImplementation(icon,(IMP)IconOfItsOwnForFile);
   TSApplyDockIcon((NSDockTile *)testDockTile,application,@"current",@"gold");
   Check(testDockTile.contentView!=nil,@"A color that differs from the icon of TeXShop is drawn in the Dock");
   method_setImplementation(icon,(IMP)NearlyAlikeIconForFile);
   TSApplyDockIcon((NSDockTile *)testDockTile,application,@"current",@"gold");
   Check(testDockTile.contentView==nil,@"The clear and tinted styles leave the Dock icon to macOS");
   {
    id style=[TSIsolatedAppKitDefaults objectForKey:TSDockIconKey],color=[TSIsolatedAppKitDefaults objectForKey:TSDockIconColorKey];
    [TSIsolatedAppKitDefaults setObject:@"current" forKey:TSDockIconKey];[TSIsolatedAppKitDefaults setObject:@"gold" forKey:TSDockIconColorKey];
    testIconStyle=NSColor.redColor;testOwnIconStyle=NSColor.greenColor;method_setImplementation(icon,(IMP)LateIconForFile);
    TSDockIconController *late=[[TSDockIconController alloc]initWithBundle:application defaults:TSIsolatedAppKitDefaults];[late restoreSavedIcon];
    Activate(@"com.apple.systempreferences");NSTimer *timer=[late valueForKey:@"styleTimer"];
    testIconStyle=NSColor.blueColor;[timer fire];
    Check(testDockTile.contentView!=nil,@"The color is drawn until the icon of TeXShop has the new style too");
    testOwnIconStyle=NSColor.blueColor;[timer fire];
    Check(testDockTile.contentView==nil,@"The Dock icon is left to macOS once the icon of TeXShop has the new style too");
    // The style changes while the activation of System Settings is still being handled.
    Activate(@"com.apple.finder");testIconStyle=NSColor.redColor;testOwnIconStyle=NSColor.greenColor;testPicturesUntilNewStyle=3;
    Activate(@"com.apple.systempreferences");
    Check(testPicturesUntilNewStyle<0,@"The style changes while System Settings is being activated");
    [(NSTimer *)[late valueForKey:@"styleTimer"] fire];
    Check(testDockTile.contentView==nil,@"A style that changes while System Settings is being activated is noticed");
    testPicturesUntilNewStyle=-1;
    [late performSelector:@selector(stopFollowingIconStyle)];
    [TSIsolatedAppKitDefaults setObject:style forKey:TSDockIconKey];[TSIsolatedAppKitDefaults setObject:color forKey:TSDockIconColorKey];
   }
   method_setImplementation(icon,original);
   [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
  }
  // A new style shows while System Settings is still in front, and nothing is looked for once it is not.
  {
   Method icon=class_getInstanceMethod(NSWorkspace.class,@selector(iconForFile:));IMP original=method_getImplementation(icon);
   testIconStyle=NSColor.redColor;method_setImplementation(icon,(IMP)StyledIconForFile);
   [dockButtons[5] performClick:nil];
   Activate(@"com.apple.finder");
   Check([dock valueForKey:@"styleTimer"]==nil,@"The icon style is looked for only while System Settings is in front");
   Activate(@"com.apple.systempreferences");
   NSTimer *timer=[dock valueForKey:@"styleTimer"];NSView *red=testDockTile.contentView;
   Check(timer.valid && timer.timeInterval==0.5,@"The icon style is looked for while System Settings is in front");
   [timer fire];
   Check(testDockTile.contentView==red,@"The same style is not drawn again");
   testIconStyle=NSColor.blueColor;[timer fire];
   Check(testDockTile.contentView!=red && ShowsIconStyle(((NSImageView *)testDockTile.contentView).image) && ShowsIconStyle(picture()),@"A new style is drawn while System Settings is in front");
   Activate(@"com.apple.finder");
   Check(!timer.valid && [dock valueForKey:@"styleTimer"]==nil,@"The icon style is no longer looked for after System Settings");
   Activate(@"com.apple.systempreferences");timer=[dock valueForKey:@"styleTimer"];[dock performSelector:@selector(stopFollowingIconStyle)];
   Check(!timer.valid,@"The search for a new style ends with the observer");
   method_setImplementation(icon,original);
   [dockButtons[3] performClick:nil];
  }
  [dockButtons[5] performClick:nil];
  Check([[dock valueForKey:@"color"]isEqual:@"chalkboard"] && testDockTile.contentView!=nil,@"The current icon keeps its color");
  NSView *drawn=testDockTile.contentView;
  [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification object:NSWorkspace.sharedWorkspace];
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  Check(testDockTile.contentView!=nil && testDockTile.contentView!=drawn,@"Activating an application draws the color again");
  drawn=testDockTile.contentView;[NSApp willChangeValueForKey:@"effectiveAppearance"];[NSApp didChangeValueForKey:@"effectiveAppearance"];
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  Check(testDockTile.contentView!=drawn,@"A new appearance draws the color again");
  @autoreleasepool{TSDockIconController *fresh=[[TSDockIconController alloc]initWithBundle:fixture defaults:TSIsolatedAppKitDefaults];[fresh restoreSavedIcon];Check([[fresh valueForKey:@"color"]isEqual:@"chalkboard"],@"A new controller restores the saved color");}
  [TSIsolatedAppKitDefaults setObject:@"invalid" forKey:TSDockIconColorKey];[dock restoreSavedIcon];
  Check(testDockTile.contentView==nil && [[picture() TIFFRepresentation]isEqual:standard],@"An unknown color falls back to the standard icon");
  [TSIsolatedAppKitDefaults removeObjectForKey:TSDockIconColorKey];[TSIsolatedAppKitDefaults setObject:@"invalid" forKey:TSDockIconKey];[dock restoreSavedIcon];
 }
 // The real profile application path must clear transient warnings and retain
 // restart warnings; no confirmation sheet is presented by this test.
 // Switching the spell checking method takes effect at once, in open documents too: it shows no warning.
 [shell selectCategoryIdentifier:TSSettingsCategorySpelling];
 NSButton *spellingButton=[owner valueForKey:@"texAwareSpellCheckButton"];
 spellingButton.state=[TSIsolatedAppKitDefaults boolForKey:@"TeXAwareSpellChecking"]?NSControlStateValueOff:NSControlStateValueOn;
 [owner texAwareSpellCheckPressed:spellingButton];
 NSView *spellingRow=Find([shell viewForCategoryIdentifier:TSSettingsCategorySpelling],@"row.catalog.spelling.1.0");
 Check(spellingRow!=nil && Find(spellingRow,@"settings.change-note")==nil,@"The actual spelling method action shows no warning");
 [shell selectCategoryIdentifier:TSSettingsCategoryDocuments];
 [windowManager setValue:sourceWindow forKey:@"activeTextWindow"];
 // The earlier encoding check left Mac OS Roman; going back to the opening value and choosing it again shows the note anew.
 [encoding selectItemWithTag:NSUTF8StringEncoding];[owner encodingChanged:encoding];
 [encoding selectItemWithTag:NSMacOSRomanStringEncoding];[owner encodingChanged:encoding];
 NSView *transientNote=Find(Find([shell viewForCategoryIdentifier:TSSettingsCategoryDocuments],@"row.catalog.documents.0.0"),@"settings.change-note");
 Check(!transientNote.hidden,@"Actual encoding action shows its warning before profile replacement");
 [windowManager setValue:nil forKey:@"activeTextWindow"];
 // The engine profile is written with the one transaction that writes several settings at once
 // (applyEngineProfileValues:); the other keys here exercise its notes and effects.
 NSMutableDictionary *replacement=[TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,YES) mutableCopy];
 replacement[AutoSaveEnabledKey]=@(![TSIsolatedAppKitDefaults boolForKey:AutoSaveEnabledKey]);
 NSInteger findMethodBefore=[TSIsolatedAppKitDefaults integerForKey:FindMethodKey];
 replacement[EncodingKey]=@"MacOSRoman";replacement[PdfMagnificationKey]=@1.75;
 [owner applyEngineProfileValues:replacement];
 Check(transientNote.hidden,@"Actual profile replacement clears a visible transient warning");
 for(NSArray *entry in @[@[TSSettingsCategoryPreview,@"row.catalog.preview.0.2"],@[TSSettingsCategoryDocuments,@"row.catalog.documents.0.0"]])Check(Find(Find([shell viewForCategoryIdentifier:entry[0]],entry[1]),@"settings.change-note").hidden,@"Profile application never creates transient zoom or encoding warnings");
 Check([TSIsolatedAppKitDefaults integerForKey:FindMethodKey]==findMethodBefore,@"A profile keeps the find method");
 Check(Find(Find([shell viewForCategoryIdentifier:TSSettingsCategoryEditor],@"row.catalog.editor.7.0"),@"settings.change-note").hidden,@"A profile never shows the find method's restart warning");
 NSArray *restartRows=@[@[TSSettingsCategoryDocuments,@"row.catalog.documents.1.0"]];
 for(NSArray *entry in restartRows)Check(!Find(Find([shell viewForCategoryIdentifier:entry[0]],entry[1]),@"settings.change-note").hidden,@"Actual profile differences show restart warnings");
 for(NSArray *entry in restartRows){[shell selectCategoryIdentifier:entry[0]];SaveNote(shell,Find([shell viewForCategoryIdentifier:entry[0]],entry[1]),argc>2?@(argv[2]):nil,@"autosave-restart");}
 [shell selectCategoryIdentifier:TSSettingsCategoryGeneral];[shell endSession];[shell beginSession];
 for(NSArray *entry in restartRows)Check(!Find(Find([shell viewForCategoryIdentifier:entry[0]],entry[1]),@"settings.change-note").hidden,@"Profile restart warnings survive category transition and reopening");
 CheckOwnerPresentation(shell);
 CheckOwnerEffects(owner,factory,theme);
 CheckOwnerEditing(owner,shell);
 CheckOwnerInvisible(owner,shell);
 CheckOwnerRuntime(owner);
 CheckOwnerSpelling(owner,shell);
 CheckOwnerNavigation(owner,shell);
 CheckOwnerLifecycle(owner,shell);
 CheckOwnerDocumentFont(owner,shell);
 CheckOwnerSearch(owner,shell);
 CheckOwnerThemeWells(owner,shell,theme);
 CheckOwnerOpacity(owner,shell,theme);
 CheckThemeActionButtons(owner,shell);
 // Complete production editing callbacks: untouched focus, Return, validation and teardown.
 NSMapTable *inputRules=[owner valueForKey:@"inputRules"];Check(inputRules.count==19,@"All nineteen production input rules are installed");
 NSTextField *tabsField=[owner valueForKey:@"tabIndentField"],*gsField=[owner valueForKey:@"gsBinPathField"],*zoomField=[owner valueForKey:@"magTextField"];
 [TSIsolatedAppKitDefaults setObject:@"" forKey:GSBinPath];gsField.stringValue=@"";
 tabsField.stringValue=@"20";[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:tabsField]];
 Check([owner control:tabsField textShouldEndEditing:[NSText new]] && [TSIsolatedAppKitDefaults integerForKey:tabsKey]==20,@"Actual Return commits tab width");
 Check([owner commitPreferenceField:gsField showError:NO reflect:YES] && [[TSIsolatedAppKitDefaults stringForKey:GSBinPath]isEqual:@""],@"Untouched empty GS path cannot acquire the previously committed tab value");
 [TSIsolatedAppKitDefaults setDouble:1.255 forKey:PdfMagnificationKey];zoomField.stringValue=@"126";
 Check([owner commitPreferenceField:zoomField showError:NO reflect:YES] && [TSIsolatedAppKitDefaults doubleForKey:PdfMagnificationKey]==1.255,@"Untouched display rounding cannot change saved magnification");
 [owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:gsField]];
 Check(![owner commitPreferenceField:gsField showError:NO reflect:NO],@"An edited empty required path fails validation without a sheet");
 TSPreferenceEditing *editing=[owner valueForKey:@"inputEditing"];[editing restoreField:gsField rule:[inputRules objectForKey:gsField] defaults:TSIsolatedAppKitDefaults];
 Check([gsField.stringValue isEqual:@""] && [owner commitPreferenceField:gsField showError:NO reflect:YES],@"Actual owner recovers the GS field's own saved value");
 // The open-PDF condition is an injected service fixture; the real field
 // commit and red-note view are used without creating a visible PDF window.
 [shell selectCategoryIdentifier:TSSettingsCategoryPreview];
 TSSettingsChangeNotes *changeNotes=[owner valueForKey:@"settingsChangeNotes"];changeNotes.hasPDFWindow=^BOOL{return YES;};
 zoomField.stringValue=@"150";[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:zoomField]];
 Check([owner control:zoomField textShouldEndEditing:[NSText new]],@"Return commits actual zoom field");
 NSView *zoomRow=Find([shell viewForCategoryIdentifier:TSSettingsCategoryPreview],@"row.catalog.preview.0.2");Check(!Find(zoomRow,@"settings.change-note").hidden,@"Actual zoom commit shows a note with the open-PDF fixture");
 SaveNote(shell,zoomRow,argc>2?@(argv[2]):nil,@"pdf-zoom");
 // Bracket wells use the edited dictionary, never the separately applied theme.
 NSMutableDictionary *editedTheme=[theme mutableCopy];editedTheme[@"SyntaxMarker"]=@[@0.1,@0.6,@0.5,@1];
 for(NSString *key in @[@"SyntaxMarkerParen",@"SyntaxMarkerCurly",@"SyntaxMarkerSquare"])[editedTheme removeObjectForKey:key];
 [owner setValue:editedTheme forKey:@"EditingColors"];[owner refreshInheritedBracketColorWells];
 for(NSString *name in @[@"markerParenColorWell",@"markerCurlyColorWell",@"markerSquareColorWell"]){NSColorWell *well=[owner valueForKey:name];NSColor *rgb=[well.color colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];Check(fabs(rgb.redComponent-[[NSColor colorWithRed:0.1 green:0.6 blue:0.5 alpha:1]colorUsingColorSpace:NSColorSpace.genericRGBColorSpace].redComponent)<0.001 && fabs(rgb.greenComponent-[[NSColor colorWithRed:0.1 green:0.6 blue:0.5 alpha:1]colorUsingColorSpace:NSColorSpace.genericRGBColorSpace].greenComponent)<0.001,@"Actual detached bracket wells inherit the edited marker");}
 Check(editedTheme[@"SyntaxMarkerParen"]==nil,@"Refreshing inherited wells does not materialize saved overrides");
 // Apply every engine profile, in both forms, through the production transaction.
 [shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
 NSPopUpButton *profiles=[owner valueForKey:@"engineProfilePopup"];
 NSView *profileRow=Find([shell viewForCategoryIdentifier:TSSettingsCategoryTypesetting],@"row.catalog.typesetting.0.4");
 Check(profiles!=nil && profileRow!=nil && [profiles isDescendantOf:profileRow] && Find(profileRow,@"settings.engine-profile-apply")==nil && [owner valueForKey:@"engineProfileWatcher"]!=nil,@"The engine profile menu is in Typesetting, without an Apply button, and follows the settings");
 NSUInteger profileRowButtons=0;for(NSView *v in [profileRow.subviews arrayByAddingObjectsFromArray:profileRow.subviews.firstObject.subviews])if([v isMemberOfClass:NSButton.class])profileRowButtons++;
 Check(profileRowButtons==0,@"No button beside the profile menu");
 // The profile row is its name and menu only; choosing a profile lists what it sets. What a profile sets is
 // still searched, without being shown: kpsewhich, BibTeX, MetaPost and UTF-8-MAC find Engine Profile by its name.
 [shell.window.contentView layoutSubtreeIfNeeded];
 NSView *typesettingPane=[shell viewForCategoryIdentifier:TSSettingsCategoryTypesetting];
 NSView *plainPopupRow=Find(typesettingPane,@"row.catalog.typesetting.0.2");
 Check(Find(profileRow,@"note.catalog-row")==nil && plainPopupRow!=nil && Find(plainPopupRow,@"note.catalog-row")==nil && NSHeight(profileRow.frame)>0 && fabs(NSHeight(profileRow.frame)-NSHeight(plainPopupRow.frame))<0.5,
       [NSString stringWithFormat:@"The engine profile row has no note and is as tall as a one-line menu row: %.1f / %.1f",NSHeight(profileRow.frame),NSHeight(plainPopupRow.frame)]);
 NSString *profileSearchText=[fixture localizedStringForKey:@"catalog.typesetting.0.4.search" value:@"" table:@"SettingsCategories"];
 __block BOOL searchTextShown=NO;
 __block void (^findShown)(NSView *)=nil;
 void (^findShownBlock)(NSView *)=^(NSView *view){
  if([view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqual:profileSearchText])searchTextShown=YES;
  for(NSView *child in view.subviews)findShown(child);
 };
 findShown=findShownBlock;findShown(typesettingPane);findShown=nil;
 Check(profileSearchText.length>40 && !searchTextShown,@"What a profile sets is in the search text, and not shown in Typesetting");
 NSString *profileTitle=[fixture localizedStringForKey:@"catalog.typesetting.0.4.title" value:nil table:@"SettingsCategories"];
 for(NSString *query in @[@"kpsewhich",@"BibTeX",@"MetaPost",@"UTF-8-MAC"]){
  Check([shell setSettingsSearchQuery:query],@"Search for what a profile sets is accepted");
  BOOL found=NO;for(TSSettingsSearchResult *result in shell.searchResults)if([result.category isEqual:TSSettingsCategoryTypesetting] && [result.targetIdentifier isEqual:@"row.catalog.typesetting.0.4"] && [result.title isEqual:profileTitle])found=YES;
  Check(found,[NSString stringWithFormat:@"Search for %@ finds Engine Profile by its name",query]);
 }
 [shell setSettingsSearchQuery:@""];[shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
 Check(profiles.target==owner && profiles.action==@selector(applyEngineProfile:),@"Choosing a profile asks the owner at once");
 __block NSMutableArray<NSString *> *effects=[NSMutableArray array];
 id token=[NSNotificationCenter.defaultCenter addObserverForName:nil object:owner queue:nil usingBlock:^(NSNotification *note){[effects addObject:note.name];Check(note.userInfo==nil,@"Profile notifications contain no transient theme dictionary");}];
 NSUInteger applied=0;
 for(NSArray<NSNumber *> *section in TSEngineProfileMenuSections())for(NSNumber *profile in section)for(NSNumber *latexmk in @[@NO,@YES]){
  NSDictionary *before=[TSIsolatedAppKitDefaults.values copy];
  NSDictionary *values=TSEngineProfileValues(profile.integerValue,latexmk.boolValue);
  [owner applyEngineProfileValues:values];applied++;
  Check(profiles.selectedTag==profile.integerValue && [profiles.titleOfSelectedItem isEqual:TSEngineProfileTitle(profile.integerValue)],@"The menu shows the applied profile");
  NSString *latexKey=values[LatexCommandKey]?LatexCommandKey:LatexGSCommandKey;
  NSTextField *latexField=[owner valueForKey:values[LatexCommandKey]?@"latexCommandTextField":@"latexGSCommandTextField"];
  Check([latexField.stringValue isEqual:values[latexKey]],@"The command fields show the applied profile");
  for(NSString *key in before)if(values[key]==nil)Check([TSIsolatedAppKitDefaults.values[key] isEqual:before[key]],[NSString stringWithFormat:@"A profile leaves %@ alone",key]);
  Check([[owner valueForKey:@"keepBackupButton"]isEnabled]==![TSIsolatedAppKitDefaults boolForKey:AutoSaveEnabledKey],@"Every shipped profile applies autosave dependency using its effective Boolean");
  Check(editorCanAddBrackets==[TSIsolatedAppKitDefaults boolForKey:EditorCanAddBracketsKey],@"Real profile refresh updates the process-wide copy");
  [effects removeAllObjects];[owner applyEngineProfileValues:values];Check(effects.count==0,@"Unchanged profile emits no runtime notifications");
  Check(![effects containsObject:@"MagnificationChangedNotification"],@"Profile leaves current PDF magnification to document state");
 }
 Check(applied==16,@"Eight profiles in two forms");
 Check(profiles.numberOfItems==8+2+3,@"Eight profiles, two separators and the General, Japanese and Other headings, without Custom when a profile matches");
 NSMutableArray *headings=[NSMutableArray array];for(NSMenuItem *item in profiles.itemArray)if(item.isSectionHeader)[headings addObject:item.title];
 Check([headings isEqual:(@[NSLocalizedString(@"General",@""),NSLocalizedString(@"Japanese",@""),NSLocalizedString(@"Other",@"")])] && [[profiles.itemArray[1] title] isEqual:@"pdfLaTeX"],@"Each block has its heading: General, Japanese and Other, each above its profiles");
 // A command typed by hand matches no profile.
 NSTextField *latexField=[owner valueForKey:@"latexGSCommandTextField"];
 [latexField selectText:nil];latexField.currentEditor.string=@"uplatex-custom";
 [owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:latexField]];
 Check([owner commitPreferenceField:latexField showError:NO reflect:YES],@"A typed command commits");
 Check(profiles.selectedTag==TSEngineProfileNone && [profiles.titleOfSelectedItem isEqual:NSLocalizedString(@"Custom",@"")] && !profiles.selectedItem.enabled,@"A typed command shows Custom, which cannot be chosen");
 NSUInteger untagged=0;for(NSMenuItem *item in profiles.itemArray)if(item.tag==TSEngineProfileNone)untagged++;
 Check(untagged==1 && profiles.selectedItem.tag==TSEngineProfileNone && !profiles.selectedItem.isSeparatorItem && !profiles.selectedItem.isSectionHeader,@"Only Custom answers to no profile; separators and the heading answer to none");
 // Every setting a profile writes but key bindings decides: one changed value shows Custom at once, wherever it is
 // changed, and putting it back shows the profile again.
 void (^drainProfiles)(void)=^{for(int i=0;i<5;i++)[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];};
 for(NSNumber *profile in @[@(TSEngineProfilePdfLaTeX),@(TSEngineProfileUpLaTeXDvipdfmx),@(TSEngineProfilePLaTeXDvipdfmx)]){
  NSDictionary *values=TSEngineProfileValues(profile.integerValue,NO);
  [owner applyEngineProfileValues:values];drainProfiles();
  Check(profiles.selectedTag==profile.integerValue,@"The applied profile is shown");
  for(NSString *key in values){
   id saved=[TSIsolatedAppKitDefaults objectForKey:key];
   id other=[values[key] isKindOfClass:NSString.class]?[values[key] stringByAppendingString:@"-other"]:@(![values[key] boolValue]+([values[key] integerValue]>1?7:0));
   [TSIsolatedAppKitDefaults setObject:other forKey:key];drainProfiles();
   // Key bindings, which the Japanese profiles turn on, do not decide: the profile stays.
   BOOL decides=TSEngineProfileKeyDecidesMatch(key);
   Check(decides ? profiles.selectedTag==TSEngineProfileNone && [profiles.titleOfSelectedItem isEqual:NSLocalizedString(@"Custom",@"")] : profiles.selectedTag==profile.integerValue,
         [NSString stringWithFormat:@"Changing %@ of %@ elsewhere shows %@",key,profile,decides?@"Custom":@"the profile still"]);
   [TSIsolatedAppKitDefaults setObject:saved forKey:key];drainProfiles();
   Check(profiles.selectedTag==profile.integerValue && profiles.numberOfItems==8+2+3,[NSString stringWithFormat:@"Putting %@ of %@ back shows the profile again",key,profile]);
  }
 }
 NSTextField *indexField=[owner valueForKey:@"makeIndexEngineField"];
 Check([indexField.stringValue isEqual:@"mendex"],@"The index program of the profile is shown");
 [indexField selectText:nil];indexField.currentEditor.string=@"makeindex";
 [owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:indexField]];
 Check([owner commitPreferenceField:indexField showError:NO reflect:YES] && [[TSIsolatedAppKitDefaults stringForKey:MakeIndexEngineKey] isEqual:@"makeindex"],@"Another index program commits");
 drainProfiles();Check(profiles.selectedTag==TSEngineProfileNone,@"Another index program typed in Settings shows Custom");
 // Choosing a profile asks; Cancel changes nothing and shows Custom again.
 Method profileSheet=class_getInstanceMethod(NSWindow.class,@selector(beginSheet:completionHandler:));
 __block NSModalResponse profileAnswer=NSModalResponseCancel;__block NSUInteger profileSheets=0;
 __block TSEngineProfile shownWhileAsking=TSEngineProfileNone;
 IMP originalSheet=method_setImplementation(profileSheet,imp_implementationWithBlock(^(NSWindow *window,NSWindow *sheet,void (^completion)(NSModalResponse)){profileSheets++;shownWhileAsking=profiles.selectedTag;completion(profileAnswer);}));
 NSDictionary *beforeChoice=[TSIsolatedAppKitDefaults.values copy];
 [profiles selectItemWithTag:TSEngineProfileXeLaTeX];[profiles sendAction:profiles.action to:profiles.target];drainProfiles();
 Check(profileSheets==1 && shownWhileAsking==TSEngineProfileXeLaTeX,@"While the sheet asks, the menu shows the profile chosen");
 Check([TSIsolatedAppKitDefaults.values isEqual:beforeChoice] && profiles.selectedTag==TSEngineProfileNone,@"Cancel changes nothing and shows Custom again");
 profileAnswer=NSModalResponseOK;
 [profiles selectItemWithTag:TSEngineProfileXeLaTeX];[profiles sendAction:profiles.action to:profiles.target];drainProfiles();
 Check(profileSheets==2 && profiles.selectedTag==TSEngineProfileXeLaTeX && [[TSIsolatedAppKitDefaults stringForKey:MakeIndexEngineKey] isEqual:@"makeindex"] && [[TSIsolatedAppKitDefaults stringForKey:LatexCommandKey] isEqual:TSEngineProfileValues(TSEngineProfileXeLaTeX,NO)[LatexCommandKey]],@"Apply in the sheet applies the chosen profile");
  // The commands have no Default buttons: choosing the profile again, while the menu shows it or Custom, asks and
 // restores its values.
 [profiles selectItemWithTag:TSEngineProfileXeLaTeX];[profiles sendAction:profiles.action to:profiles.target];drainProfiles();
 Check(profileSheets==3 && shownWhileAsking==TSEngineProfileXeLaTeX && profiles.selectedTag==TSEngineProfileXeLaTeX,@"Choosing the profile shown asks again");
 NSArray *restoredKeys=@[TexCommandKey,LatexCommandKey,BibTeXengineKey,MakeIndexEngineKey,MetaPostEngineKey];
 for(NSString *key in restoredKeys){
  Check(TSEngineProfileValues(TSEngineProfileXeLaTeX,NO)[key]!=nil,[NSString stringWithFormat:@"XeLaTeX sets %@",key]);
  [TSIsolatedAppKitDefaults setObject:@"typed by hand" forKey:key];drainProfiles();
  Check(profiles.selectedTag==TSEngineProfileNone,[NSString stringWithFormat:@"A command typed for %@ shows Custom",key]);
  [profiles selectItemWithTag:TSEngineProfileXeLaTeX];[profiles sendAction:profiles.action to:profiles.target];drainProfiles();
  Check(profiles.selectedTag==TSEngineProfileXeLaTeX && [[TSIsolatedAppKitDefaults stringForKey:key] isEqual:TSEngineProfileValues(TSEngineProfileXeLaTeX,NO)[key]],[NSString stringWithFormat:@"Choosing the profile from Custom restores %@",key]);
 }
 Check(profileSheets==3+restoredKeys.count,@"Each choice of a profile asks once");
 Check(Find(shell.window.contentView,@"settings.1062")==nil && Find(shell.window.contentView,@"settings.1070")==nil && Find(shell.window.contentView,@"settings.1067")==nil && Find(shell.window.contentView,@"settings.1073")==nil && ![owner respondsToSelector:NSSelectorFromString(@"defaultEngineCall:")],@"The command rows have no Default buttons");
 method_setImplementation(profileSheet,originalSheet);
 [shell.window makeFirstResponder:nil];
 [NSNotificationCenter.defaultCenter removeObserver:token];
 [TSIsolatedAppKitDefaults setObject:@"round" forKey:TSDockIconKey];[dock restoreSavedIcon];
 {
  // Closing Settings starts the test document of LaTeX Panel again from the sample, with nothing to undo.
  NSTextView *sample=owner.latexPanelPane.testDocument.textView;
  Check(sample!=nil && [owner valueForKey:@"prefsWindow"]==shell.window,@"the test document of LaTeX Panel is in the window of Settings");
  [sample insertText:@"typed " replacementRange:NSMakeRange(0,0)];
  sample.selectedRange=NSMakeRange(0,3);
  [(id<NSWindowDelegate>)owner windowWillClose:[NSNotification notificationWithName:NSWindowWillCloseNotification object:shell.window]];
  Check([sample.string isEqualToString:[TSTestDocumentView sampleText]] && NSEqualRanges(sample.selectedRange,TSTestDocumentView.sampleSelectedRange) && !sample.undoManager.canUndo,@"closing Settings starts the test document again from the sample");
 }
 NSUInteger oldThemeGeneration=[[owner valueForKey:@"themeOperationGeneration"]unsignedIntegerValue],oldEngineGeneration=[[owner valueForKey:@"enginePathSearchGeneration"]unsignedIntegerValue];
 [owner finishPreferencesForTermination];
 Check([[owner valueForKey:@"themeOperationGeneration"]unsignedIntegerValue]>oldThemeGeneration && [[owner valueForKey:@"enginePathSearchGeneration"]unsignedIntegerValue]>oldEngineGeneration,@"Actual termination invalidates stale theme and engine completions");
 Check(editing.editedField==nil,@"Actual termination clears edited-field ownership");
 Check([[TSIsolatedAppKitDefaults stringForKey:TSDockIconKey]isEqual:@"round"],@"Preference termination preserves the saved Dock choice for next launch");
 Check([[owner valueForKey:@"endingPreferences"]boolValue] && ![[owner valueForKey:@"ownsFontPanel"]boolValue],@"Actual termination releases preference editing ownership");
 if(argc>2)WriteWordingReview(shell,@(argv[2]));
 [shell endSession];Check(!shell.window.visible,@"Closing session stays headless");
 puts("PASS: actual owner, complete localized shell, real keyboard provider, sidebar width limits and inert navigation");
}return 0;}
