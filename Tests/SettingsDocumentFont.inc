// The source font in the real Settings owner: the default font of a new user (the monospaced system font), its name,
// the Restore Default button, the Font panel kept to the size saved, and a saved font that is kept as it is. The Font
// panel and the key window are stand-ins; nothing is shown and the settings stay in memory.
#import "TSFontSupport.h"
// As TSSettingsFontDestination in TSPreferences.m.
enum { SettingsFontDocument=1, SettingsFontConsole=2 };
@interface TSPreferences (DocumentFontRegression)
- (IBAction)restoreDefaultDocumentFont:(id)sender;
@end
@interface SettingsDocumentFontPanel:SettingsFontPanelBoundary
@property BOOL visible;
@end
@implementation SettingsDocumentFontPanel
- (BOOL)isVisible { return self.visible; }
@end
@interface SettingsDocumentFontManager:SettingsFontManagerBoundary
@property NSFont *selected;
@property NSUInteger selections;
@end
@implementation SettingsDocumentFontManager
- (void)setSelectedFont:(NSFont *)font isMultiple:(BOOL)multiple { self.selected=font; self.selections++; }
@end
static SettingsDocumentFontManager *documentFontManager;
static id DocumentFontManager(id receiver,SEL selector){return documentFontManager;}
static BOOL SameDocumentFont(NSFont *a,NSFont *b){return a && b && [a.fontName isEqual:b.fontName] && a.pointSize==b.pointSize;}
static NSFont *SavedDocumentFont(void){return TSArchivedFont([TSIsolatedAppKitDefaults objectForKey:DocumentFontKey]);}
static void CheckOwnerDocumentFont(TSPreferences *owner,TSSettingsWindowController *shell)
{
    NSDictionary *saved=[TSIsolatedAppKitDefaults.values copy];
    Method fontMethod=class_getClassMethod(NSFontManager.class,@selector(sharedFontManager));
    documentFontManager=[SettingsDocumentFontManager new];
    SettingsDocumentFontPanel *panel=[SettingsDocumentFontPanel new];documentFontManager.panel=panel;
    IMP oldFont=method_setImplementation(fontMethod,(IMP)DocumentFontManager);
    Method key=class_getInstanceMethod(NSWindow.class,@selector(isKeyWindow)),main=class_getInstanceMethod(NSWindow.class,@selector(isMainWindow));
    IMP oldKey=method_setImplementation(key,(IMP)NavigationKey),oldMain=method_setImplementation(main,(IMP)NavigationKey);
    navigationTestWindow=shell.window;navigationTestKey=YES;
    [owner setValue:@NO forKey:@"endingPreferences"];
    [shell selectCategoryIdentifier:TSSettingsCategoryEditor];
    NSTextField *field=[owner valueForKey:@"documentFontTextField"];NSButton *button=[owner valueForKey:@"documentFontDefaultButton"];
    Check(field!=nil && button!=nil && button.action==@selector(restoreDefaultDocumentFont:),@"The source font row has its name and the Restore Default button");
    NSFont *mono12=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular],*menlo14=[NSFont fontWithName:@"Menlo-Regular" size:14];
    NSFont *helvetica12=[NSFont fontWithName:@"Helvetica" size:12],*semibold=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightSemibold];
    // The default font at the default size (13 points).
    NSFont *mono13=[NSFont monospacedSystemFontOfSize:TSDefaultDocumentFontSize weight:NSFontWeightRegular];

    // A new user's source font is checked where the first owner is made (SettingsProductShell.m).

    // The name in Settings and the button, for saved fonts; a saved font is never changed, Helvetica 12 included.
    // The button is dimmed only for the default font at the default size.
    NSFont *menlo13=[NSFont fontWithName:@"Menlo-Regular" size:13],*semibold13=[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightSemibold];
    NSArray *rows=@[@[mono13,@"SF Mono Regular - 13",@NO],@[mono12,@"SF Mono Regular - 12",@YES],@[menlo13,[menlo13.displayName stringByAppendingString:@" - 13"],@YES],@[semibold13,@"",@YES],@[helvetica12,[helvetica12.displayName stringByAppendingString:@" - 12"],@YES],
                    @[menlo14,[menlo14.displayName stringByAppendingString:@" - 14"],@YES],@[semibold,@"",@YES],@[NSNull.null,@"SF Mono Regular - 13",@NO]];
    for(NSArray *row in rows){
        NSData *data=row[0]==NSNull.null?nil:[NSArchiver archivedDataWithRootObject:row[0]];
        if(data)[TSIsolatedAppKitDefaults setObject:data forKey:DocumentFontKey];else[TSIsolatedAppKitDefaults removeObjectForKey:DocumentFontKey];
        [owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
        NSString *label=row[0]==NSNull.null?@"no saved font":[(NSFont *)row[0] fontName];
        if([row[1] length])Check([field.stringValue isEqual:row[1]],[NSString stringWithFormat:@"%@ is shown as %@, not %@",label,row[1],field.stringValue]);
        else Check([field.stringValue hasPrefix:@"SF Mono "] && ![field.stringValue containsString:@"."],[NSString stringWithFormat:@"%@ is shown as SF Mono: %@",label,field.stringValue]);
        Check(button.enabled==[row[2] boolValue],[NSString stringWithFormat:@"Restore Default is %@ for %@",[row[2] boolValue]?@"enabled":@"dimmed",label]);
        id after=[TSIsolatedAppKitDefaults objectForKey:DocumentFontKey];
        Check(data?[after isEqual:data]:after==nil,[label stringByAppendingString:@": the saved font is kept as it is"]);
    }

    // Restore Default: the default font at the default size, saved and announced with SaveDocumentFont on;
    // the other attributes of the source font stay.
    NSDictionary *attributes=@{@"TestAttribute":@"kept"};
    [TSIsolatedAppKitDefaults setObject:[NSArchiver archivedDataWithRootObject:attributes] forKey:DocumentFontAttributesKey];
    [TSIsolatedAppKitDefaults setObject:[NSArchiver archivedDataWithRootObject:menlo14] forKey:DocumentFontKey];
    [TSIsolatedAppKitDefaults setBool:NO forKey:SaveDocumentFontKey];
    [owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
    __block NSUInteger notes=0;__block BOOL savedWhenNoted=NO;
    id observer=[NSNotificationCenter.defaultCenter addObserverForName:DocumentFontChangedNotification object:owner queue:nil usingBlock:^(NSNotification *note){
        notes++;savedWhenNoted=[TSIsolatedAppKitDefaults boolForKey:SaveDocumentFontKey] && SavedDocumentFont()!=nil;}];
    NSUInteger selections=documentFontManager.selections;
    [owner restoreDefaultDocumentFont:button];
    Check(SameDocumentFont(SavedDocumentFont(),mono13) && notes==1 && savedWhenNoted,@"Restore Default saves the default font at the default size, not the size of Menlo 14, then tells the documents");
    Check([field.stringValue isEqual:@"SF Mono Regular - 13"] && !button.enabled,@"After Restore Default, Settings names the default font at 13 points and dims the button");
    Check([[TSIsolatedAppKitDefaults objectForKey:DocumentFontAttributesKey] isEqual:[NSArchiver archivedDataWithRootObject:attributes]],@"Restore Default keeps the other attributes of the source font");
    Check(documentFontManager.selections==selections,@"Restore Default leaves the Font panel alone when it is not open");

    // The Font panel shows the size again only while it is open for the source font of Settings in the key window.
    NSArray *panelCases=@[@[@YES,@YES,@(SettingsFontConsole),@YES,@NO,@"open for the console font"],
                          @[@YES,@YES,@(SettingsFontDocument),@YES,@NO,@"made its target by another window",@"other"],
                          @[@YES,@NO,@(SettingsFontDocument),@YES,@NO,@"open for another window"],
                          @[@YES,@YES,@(SettingsFontDocument),@NO,@NO,@"open while Settings is not the key window"],
                          @[@NO,@YES,@(SettingsFontDocument),@YES,@NO,@"closed"],
                          @[@YES,@YES,@(SettingsFontDocument),@YES,@YES,@"open for the source font of Settings"]];
    for(NSArray *item in panelCases){
        [TSIsolatedAppKitDefaults setObject:[NSArchiver archivedDataWithRootObject:menlo14] forKey:DocumentFontKey];
        [owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
        panel.visible=[item[0] boolValue];[owner setValue:item[1] forKey:@"ownsFontPanel"];[owner setValue:item[2] forKey:@"fontEditingContext"];
        navigationTestKey=[item[3] boolValue];selections=documentFontManager.selections;documentFontManager.target=item.count>6?[NSObject new]:nil;
        [owner restoreDefaultDocumentFont:button];
        BOOL synced=documentFontManager.selections==selections+1 && SameDocumentFont(documentFontManager.selected,mono13);
        Check(synced==[item[4] boolValue],[NSString stringWithFormat:@"Restore Default %@ the Font panel %@",[item[4] boolValue]?@"updates":@"leaves",item[5]]);
        Check(SameDocumentFont(SavedDocumentFont(),mono13),[@"Restore Default saves the default font with the Font panel " stringByAppendingString:item[5]]);
    }
    navigationTestKey=YES;documentFontManager.target=nil;

    // From the Font panel: a size out of 1-288 is saved kept to it and the panel is given that font; a size that is
    // not finite is not saved. Changing the size, restoring and changing again keep the name, size and button right.
    [owner setValue:@YES forKey:@"ownsFontPanel"];[owner setValue:@(SettingsFontDocument) forKey:@"fontEditingContext"];
    NSFont *(^sized)(NSFont *,CGFloat)=^NSFont *(NSFont *font,CGFloat size){return [NSFont fontWithDescriptor:font.fontDescriptor size:size];};
    [TSIsolatedAppKitDefaults setBool:NO forKey:SaveDocumentFontKey];
    notes=0;documentFontManager.converted=sized(menlo14,289);
    [owner changeFont:documentFontManager];
    Check(SameDocumentFont(SavedDocumentFont(),sized(menlo14,288)) && notes==1 && savedWhenNoted && SameDocumentFont(documentFontManager.selected,sized(menlo14,288)),
          @"289 points from the Font panel are saved as 288 with SaveDocumentFont on before the documents are told, and the panel shows 288");
    Check([field.stringValue isEqual:[menlo14.displayName stringByAppendingString:@" - 288"]],[@"Settings shows the size kept: " stringByAppendingString:field.stringValue]);
    documentFontManager.converted=sized(mono12,0.5);[owner changeFont:documentFontManager];
    Check(SameDocumentFont(SavedDocumentFont(),sized(mono12,1)) && SameDocumentFont(documentFontManager.selected,sized(mono12,1)),@"0.5 points from the Font panel are saved as 1");
    NSFont *infinite=sized(mono12,INFINITY);
    if(!isfinite(infinite.pointSize)){
        NSData *before=[TSIsolatedAppKitDefaults objectForKey:DocumentFontKey];NSUInteger noted=notes;
        documentFontManager.converted=infinite;[owner changeFont:documentFontManager];
        Check([[TSIsolatedAppKitDefaults objectForKey:DocumentFontKey] isEqual:before] && notes==noted,@"A size that is not finite from the Font panel is not saved");
    }else printf("note: AppKit gives no font of an infinite size here\n");
    documentFontManager.converted=sized(menlo14,18);[owner changeFont:documentFontManager];
    Check(button.enabled && [field.stringValue isEqual:[menlo14.displayName stringByAppendingString:@" - 18"]],@"After a size change in the Font panel, Restore Default can be pressed");
    [owner restoreDefaultDocumentFont:button];
    Check(SameDocumentFont(SavedDocumentFont(),mono13) && !button.enabled && SameDocumentFont(documentFontManager.selected,mono13),@"Restore Default after a size change gives the default size and shows it in the panel");
    documentFontManager.converted=sized(mono12,22);[owner changeFont:documentFontManager];
    Check(SameDocumentFont(SavedDocumentFont(),sized(mono12,22)) && button.enabled && [field.stringValue isEqual:@"SF Mono Regular - 22"],@"A size change after Restore Default keeps the default font and its name, and Restore Default can be pressed again");
    [owner restoreDefaultDocumentFont:button];
    Check(SameDocumentFont(SavedDocumentFont(),mono13) && !button.enabled && [field.stringValue isEqual:@"SF Mono Regular - 13"],@"Restore Default from SF Mono 22 gives SF Mono 13");
    documentFontManager.converted=sized(semibold,22);[owner changeFont:documentFontManager];
    Check(button.enabled,@"A bold default font can be restored to Regular");
    Check([[TSIsolatedAppKitDefaults objectForKey:DocumentFontAttributesKey] isEqual:[NSArchiver archivedDataWithRootObject:attributes]],@"The Font panel and Restore Default keep the other attributes of the source font");

    [NSNotificationCenter.defaultCenter removeObserver:observer];
    method_setImplementation(fontMethod,oldFont);method_setImplementation(key,oldKey);method_setImplementation(main,oldMain);
    navigationTestWindow=nil;documentFontManager=nil;[owner setValue:@NO forKey:@"ownsFontPanel"];
    TSIsolatedAppKitDefaults.values=[saved mutableCopy];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];[shell beginSession];
    puts("PASS: the source font of Settings: SF Mono for a new user and by name, saved fonts kept, Restore Default and the Font panel kept to 1-288 points");
}
