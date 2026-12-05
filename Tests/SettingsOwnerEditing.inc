// Regression sequences use the real owner and AppKit field editor. Only the
// alert presentation boundary is replaced, so no sheet can reach the screen.
@interface TSPreferences (EditingRegression)
- (BOOL)windowShouldClose:(NSWindow *)window;
- (BOOL)finishPreferenceEditing:(BOOL)showError;
- (void)windowDidResignKey:(NSNotification *)notification;
- (void)windowDidBecomeKey:(NSNotification *)notification;
- (void)refreshTypesettingSettingsFromDefaults:(NSUserDefaults *)defaults;
- (void)refreshEngineProfileFromDefaults:(NSUserDefaults *)defaults;
- (void)menuNeedsUpdate:(NSMenu *)menu;
- (void)refreshAlternateEngineFromDefaults:(NSUserDefaults *)defaults;
- (NSViewController *)alternateEngineInfoController;
- (NSViewController *)programLineInfoController;
@end
NSArray<NSArray<NSString *> *> *TSProgramLineInfoItems(void);
NSArray<NSArray<NSString *> *> *TSAlternateEnginePrograms(void);
NSArray<NSString *> *TSAlternateEngineInfoLines(NSMenu *mainMenu);
static NSUInteger ownerAlertCount;
static NSAlert *capturedOwnerAlert;
static void (^ownerAlertCompletion)(NSModalResponse);
static void CaptureOwnerAlert(NSAlert *alert, SEL selector, NSWindow *window, void (^completion)(NSModalResponse)) {
    ownerAlertCount++;capturedOwnerAlert=alert;
    Check(ownerAlertCompletion == nil, @"One outstanding validation warning");
    ownerAlertCompletion = [completion copy];
}
// The engine profile sheet is a window of its own: it is captured where Settings begins it.
static NSWindow *capturedOwnerSheet, *capturedOwnerSheetParent;
static void CaptureOwnerSheet(NSWindow *parent, SEL selector, NSWindow *sheet, void (^completion)(NSModalResponse)) {
    ownerAlertCount++;capturedOwnerSheet=sheet;capturedOwnerSheetParent=parent;
    Check(ownerAlertCompletion == nil, @"One outstanding sheet");
    ownerAlertCompletion = [completion copy];
}
static void FinishOwnerAlert(NSModalResponse response) {
    void (^completion)(NSModalResponse) = ownerAlertCompletion;
    ownerAlertCompletion = nil;
    Check(completion != nil, @"The actual validation path supplied a completion");
    completion(response);
}
static void EditOwnerField(TSPreferences *owner, NSTextField *field, NSString *text) {
    [field selectText:nil];
    NSText *editor = field.currentEditor;
    Check(editor != nil, @"Actual AppKit field editor is attached");
    editor.string = text;
    [owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
}
static NSURL *ownerOpenedURL;
static BOOL OwnerOpenURL(id receiver, SEL selector, NSURL *url) { ownerOpenedURL=url; return YES; }
// Engine File lists the engine files of the Engines folder, as a document's toolbar does,
// and follows the folder while Settings is open.
// The Alternate Engine is chosen like the engine file, from the built-in programs and the engine
// files, and its info button tells where the command is and its key as the menu has it now.
static void CheckOwnerAlternateEngine(TSPreferences *owner, TSSettingsWindowController *shell) {
    NSFileManager *files=NSFileManager.defaultManager;
    NSString *savedEnginePath=EnginePath;
    NSString *engines=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"texshop-alternate-engines-%d",getpid()]];
    [files removeItemAtPath:engines error:NULL];[files createDirectoryAtPath:engines withIntermediateDirectories:YES attributes:nil error:NULL];
    for(NSString *file in @[@"pdflatexmk.engine",@"LuaLaTeX.engine"])[@"" writeToFile:[engines stringByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    EnginePath=engines;
    [TSIsolatedAppKitDefaults removeObjectForKey:AlternateEngineKey];
    [shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
    [owner refreshTypesettingSettingsFromDefaults:TSIsolatedAppKitDefaults];
    NSPopUpButton *alternate=[owner valueForKey:@"alternateEnginePopup"];
    NSArray *(^names)(void)=^NSArray *{NSMutableArray *list=[NSMutableArray array];for(NSMenuItem *item in alternate.itemArray)[list addObject:item.isSeparatorItem?@"-":item.representedObject];return list;};
    NSArray *programs=@[@"pdftex",@"pdflatex",@"tex",@"latex",@"personaltex",@"personallatex"];
    Check([names() isEqual:[programs arrayByAddingObjectsFromArray:@[@"-",@"LuaLaTeX",@"pdflatexmk"]]],@"Alternate Engine lists the built-in programs, plain TeX first, then the engine files");
    Check([[TSIsolatedAppKitDefaults stringForKey:AlternateEngineKey] isEqual:@"pdflatexmk"] && [alternate.selectedItem.representedObject isEqual:@"pdflatexmk"],@"The factory Alternate Engine is shown");
    NSArray *builtIn=TSAlternateEnginePrograms();
    BOOL titled=builtIn.count==programs.count;for(NSUInteger i=0;titled && i<programs.count;i++)titled=[builtIn[i][0] isEqual:programs[i]] && [[alternate itemAtIndex:(NSInteger)i].title isEqual:builtIn[i][1]] && [builtIn[i][1] hasPrefix:i%2==0?@"plain TeX":@"LaTeX"] && [builtIn[i][1] length]>9;
    Check(titled,@"Each built-in program is named with its method");
    [TSIsolatedAppKitDefaults setObject:@"PDFLaTeX" forKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
    Check([alternate.selectedItem.representedObject isEqual:@"pdflatex"] && [alternate.itemArray.firstObject.representedObject isEqual:@"pdftex"],@"A built-in program is found in any case, as the typesetting does");
    [TSIsolatedAppKitDefaults setObject:@"luaLATEX" forKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
    Check([alternate.selectedItem.representedObject isEqual:@"LuaLaTeX"],@"An engine file is found in any case");
    // As the typesetting does, a stored name is trimmed, and bibtex, makeindex and metapost are understood.
    [TSIsolatedAppKitDefaults setObject:@" PDFLaTeX \n" forKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
    Check([alternate.selectedItem.representedObject isEqual:@"pdflatex"] && [[TSIsolatedAppKitDefaults stringForKey:AlternateEngineKey] isEqual:@" PDFLaTeX \n"],@"A built-in program with spaces around it is found, and the stored value stays");
    [TSIsolatedAppKitDefaults setObject:@" luaLaTeX\t" forKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
    Check([alternate.selectedItem.representedObject isEqual:@"LuaLaTeX"],@"An engine file with spaces around it is found");
    for(NSString *old in @[@"bibtex",@" MakeIndex ",@"metapost"]){
        [TSIsolatedAppKitDefaults setObject:old forKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
        NSString *shown=[old stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        Check(alternate.indexOfSelectedItem==0 && [alternate.titleOfSelectedItem isEqual:shown] && [alternate.selectedItem.representedObject isEqual:old] && [alternate itemAtIndex:1].isSeparatorItem,[NSString stringWithFormat:@"%@, which the typesetting understands, is shown as itself",shown]);
    }
    [TSIsolatedAppKitDefaults setObject:@"Gone" forKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
    NSString *missing=[NSString stringWithFormat:NSLocalizedString(@"%@ (Not Found)",nil),@"Gone"];
    Check([alternate.titleOfSelectedItem isEqual:missing] && alternate.indexOfSelectedItem==0 && [alternate itemAtIndex:1].isSeparatorItem,@"An Alternate Engine that is nowhere stays shown as not found");
    [TSIsolatedAppKitDefaults setObject:@"" forKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
    Check([alternate.titleOfSelectedItem isEqual:NSLocalizedString(@"None",nil)] && alternate.indexOfSelectedItem==0,@"An empty Alternate Engine is shown as None");
    [alternate selectItemAtIndex:[names() indexOfObject:@"latex"]];[alternate sendAction:alternate.action to:alternate.target];
    Check([[TSIsolatedAppKitDefaults stringForKey:AlternateEngineKey] isEqual:@"latex"] && alternate.numberOfItems==9,@"Choosing a built-in program stores the name the typesetting understands");
    [@"" writeToFile:[engines stringByAppendingPathComponent:@"Added.engine"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [owner menuNeedsUpdate:alternate.menu];
    [alternate selectItemAtIndex:[names() indexOfObject:@"Added"]];[alternate sendAction:alternate.action to:alternate.target];
    Check([[TSIsolatedAppKitDefaults stringForKey:AlternateEngineKey] isEqual:@"Added"],@"The Alternate Engine menu follows the folder and stores an engine file by its name");
    NSButton *edit=[owner valueForKey:@"editAlternateEnginesButton"];
    Check(edit.enabled && [edit.identifier isEqual:@"settings.alternate-engine-edit"] && edit.action==@selector(openEnginesFolder:) && edit.superview==alternate.superview && [edit.title isEqual:[[NSBundle mainBundle] localizedStringForKey:@"catalog.typesetting.0.1.button" value:nil table:@"SettingsCategories"]],@"Edit Engine List is beside the Alternate Engine too");
    NSButton *info=[owner valueForKey:@"alternateEngineInfoButton"];
    NSView *row=info.superview;while(row && ![row.identifier hasPrefix:@"row."])row=row.superview;
    NSTextField *name=(NSTextField *)Find(row,@"label.catalog-row");
    [shell.window.contentView layoutSubtreeIfNeeded];
    NSRect infoFrame=[row convertRect:info.bounds fromView:info],nameFrame=[row convertRect:name.bounds fromView:name];
    CGFloat textEnd=NSMinX(nameFrame)+[name.attributedStringValue size].width;
    Check([row.identifier isEqual:@"row.catalog.typesetting.0.3"] && info.action==@selector(showAlternateEngineInfo:) && info.accessibilityLabel.length>0 && NSMinX(infoFrame)>=textEnd && NSMinX(infoFrame)<textEnd+16 && NSMidY(infoFrame)>NSMinY(nameFrame) && NSMidY(infoFrame)<NSMaxY(nameFrame) && NSMaxX(infoFrame)<NSMinX([row convertRect:alternate.bounds fromView:alternate]),@"The info button follows the name of the Alternate Engine");
    // The info names the menu, the item it replaces, the modifiers and the key as the menu has them now.
    NSMenu *main=[NSMenu new],*typeset=[[NSMenu alloc] initWithTitle:@"Typeset"];
    [main addItemWithTitle:@"Typeset" action:NULL keyEquivalent:@""].submenu=typeset;
    NSMenuItem *base=[typeset addItemWithTitle:@"Typeset" action:@selector(doTypeset:) keyEquivalent:@"t"];base.keyEquivalentModifierMask=NSEventModifierFlagCommand;
    NSMenuItem *trash=[typeset addItemWithTitle:@"Trash Aux & Typeset" action:@selector(doTypeset:) keyEquivalent:@"t"];trash.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagOption;trash.alternate=YES;
    NSMenuItem *item=[typeset addItemWithTitle:@"Typeset with Alternate Engine" action:@selector(doAlternateTypeset:) keyEquivalent:@"t"];item.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagOption|NSEventModifierFlagControl;item.alternate=YES;
    NSArray *lines=TSAlternateEngineInfoLines(main);
    // Sentences of one paragraph: a space between them, none after a full-width full stop.
    NSString *(^join)(NSString *,NSString *)=^NSString *(NSString *a,NSString *b){return [a hasSuffix:@"。"]?[a stringByAppendingString:b]:[NSString stringWithFormat:@"%@ %@",a,b];};
    NSString *purpose=join([[NSBundle mainBundle] localizedStringForKey:@"catalog.typesetting.0.3.note" value:nil table:@"SettingsCategories"],NSLocalizedString(@"Typesets once with this engine instead of the one chosen in the toolbar.",nil));
    NSString *where=[NSString stringWithFormat:NSLocalizedString(@"In the %1$@ menu, this item appears in place of %2$@ while you hold %3$@.",nil),@"Typeset",@"Typeset",@"⌃⌥"];
    NSString *key=[NSString stringWithFormat:NSLocalizedString(@"Key: %@",nil),@"⌃⌥⌘T"];
    Check(lines.count==4 && [lines[0] isEqual:@"Typeset with Alternate Engine"] && [lines[1] isEqual:purpose] && [lines[2] isEqual:join(where,key)] && [lines[3] containsString:@"% !TEX TS-program"] && ![[lines componentsJoinedByString:@" "] containsString:@"pdflatexmk"],@"The info tells what the engine is for and what the command does, then where the item is and its key in one paragraph, then what takes precedence");
    item.alternate=NO;item.keyEquivalent=@"y";item.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagShift;
    lines=TSAlternateEngineInfoLines(main);
    Check([lines[2] isEqual:join([NSString stringWithFormat:NSLocalizedString(@"This item is in the %@ menu.",nil),@"Typeset"],[NSString stringWithFormat:NSLocalizedString(@"Key: %@",nil),@"⇧⌘Y"])],@"A changed shortcut is told as the menu has it");
    item.keyEquivalent=@"";lines=TSAlternateEngineInfoLines(main);
    Check([lines[2] hasSuffix:NSLocalizedString(@"No key is assigned.",nil)],@"An item without a key says so");
    Check(TSAlternateEngineInfoLines(nil).count==3,@"Without the menu item the info still says what the engine does");
    NSViewController *infoController=[owner alternateEngineInfoController];
    NSStackView *content=(NSStackView *)infoController.view;
    Check([content isKindOfClass:NSStackView.class] && content.arrangedSubviews.count==TSAlternateEngineInfoLines(NSApp.mainMenu).count,@"The popover shows each line of the info");
    // The popover takes the size of the text with its margins, which the popover would otherwise leave out.
    Check(infoController.preferredContentSize.width>=300+content.edgeInsets.left+content.edgeInsets.right && content.edgeInsets.left>=16 && content.edgeInsets.right>=16 && infoController.preferredContentSize.height>=content.fittingSize.height,[NSString stringWithFormat:@"The popover keeps its margins: %@",NSStringFromSize(infoController.preferredContentSize)]);
    [TSIsolatedAppKitDefaults removeObjectForKey:AlternateEngineKey];[owner refreshAlternateEngineFromDefaults:TSIsolatedAppKitDefaults];
    [files removeItemAtPath:engines error:NULL];
    EnginePath=savedEnginePath;
}
// The info button of Typeset New Documents With: after the name, before the menu; the popover says how a document names
// its engine, with every name that typesetting knows beside the place in Settings of the command it runs, and shows
// every line whole in both appearances.
static void CheckOwnerProgramLineInfo(TSPreferences *owner, TSSettingsWindowController *shell) {
    [shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
    [shell.window.contentView layoutSubtreeIfNeeded];
    NSBundle *bundle=NSBundle.mainBundle;
    NSString *(^table)(NSString *)=^NSString *(NSString *key){return [bundle localizedStringForKey:key value:@"?" table:@"SettingsCategories"];};
    NSButton *info=[owner valueForKey:@"programLineInfoButton"];
    NSView *row=info.superview;while(row && ![row.identifier hasPrefix:@"row."])row=row.superview;
    NSTextField *name=(NSTextField *)Find(row,@"label.catalog-row");
    NSView *menu=Find(row,@"settings.181");
    NSRect infoFrame=[row convertRect:info.bounds fromView:info],nameFrame=[row convertRect:name.bounds fromView:name];
    CGFloat textEnd=NSMinX(nameFrame)+[name.attributedStringValue size].width;
    Check([row.identifier isEqual:@"row.catalog.typesetting.0.0"] && [info.identifier isEqual:@"settings.program-line-info"] && info.action==@selector(showProgramLineInfo:) && info.target==owner && !info.bordered && info.image!=nil && info.title.length==0
          && [info.accessibilityLabel isEqual:table(@"catalog.typesetting.0.0.info")] && [info.toolTip isEqual:info.accessibilityLabel]
          && NSMinX(infoFrame)>=textEnd && NSMinX(infoFrame)<textEnd+16 && NSMidY(infoFrame)>NSMinY(nameFrame) && NSMidY(infoFrame)<NSMaxY(nameFrame)
          && menu!=nil && NSMaxX(infoFrame)<NSMinX([row convertRect:menu.bounds fromView:menu]),@"The info button follows the name of Typeset New Documents With");
    NSButton *alternateInfo=[owner valueForKey:@"alternateEngineInfoButton"];
    Check(NSEqualSizes(info.image.size,alternateInfo.image.size) && [info.contentTintColor isEqual:alternateInfo.contentTintColor] && NSEqualSizes(infoFrame.size,[alternateInfo convertRect:alternateInfo.bounds toView:nil].size),@"The info button looks like that of the Alternate Engine");
    Check([table(@"catalog.typesetting.0.0.note") containsString:@"% !TEX TS-program"] && [table(@"catalog.typesetting.0.0.info") containsString:@"% !TEX TS-program"],@"The note and the info button name the same line");
    // The names, in the order of the popover, and what they run.
    NSArray<NSArray<NSString *> *> *items=TSProgramLineInfoItems();
    NSMutableArray<NSString *> *names=[NSMutableArray array];NSMutableDictionary<NSString *,NSString *> *meanings=[NSMutableDictionary dictionary];
    NSMutableString *all=[NSMutableString string];
    NSUInteger separators=0;NSMutableArray<NSString *> *afterSeparators=[NSMutableArray array];
    for(NSUInteger i=0;i<items.count;i++){NSArray<NSString *> *item=items[i];
        if([item[0] isEqual:@"separator"]){separators++;Check(item.count==1 && i+1<items.count,@"A separator stands between parts");if(i+1<items.count)[afterSeparators addObject:items[i+1][1]];continue;}
        Check([@[@"heading",@"section",@"text",@"code",@"name"] containsObject:item[0]] && item.count==([item[0] isEqual:@"name"]?3:2) && item[1].length>0 && ![item[1] isEqual:@"?"],[NSString stringWithFormat:@"A line of the info: %@",item]);
        if([item[0] isEqual:@"name"]){[names addObject:item[1]];meanings[item[1]]=item[2];}
        [all appendFormat:@"%@\n",[item componentsJoinedByString:@" "]];
    }
    Check([items.firstObject[0] isEqual:@"heading"] && [items.firstObject[1] containsString:@"% !TEX TS-program"],@"The info begins with a heading that names the line");
    Check(separators==3 && [afterSeparators isEqual:@[NSLocalizedString(@"Built-in names",nil),NSLocalizedString(@"Engine files",nil),NSLocalizedString(@"Root files",nil)]],
          [NSString stringWithFormat:@"A line comes before the built-in names, the engine files and root files: %@",afterSeparators]);
    Check([names isEqual:@[@"pdftex",@"pdflatex",@"tex",@"latex",@"personaltex",@"personallatex",@"bibtex",@"makeindex",@"metapost",@"lualatex",@"xelatex",@"xetex",@"pdflatexmk"]],[NSString stringWithFormat:@"Every built-in name in the order of the fields, then engine files: %@",names]);
    for(NSString *file in @[@"LuaLaTeX.engine",@"XeLaTeX.engine",@"XeTeX.engine",@"pdflatexmk.engine"]){
        Check([meanings[file.stringByDeletingPathExtension.lowercaseString] isEqual:file],[NSString stringWithFormat:@"%@ is named without .engine and in lower case",file]);
    }
    NSString *(^field)(NSString *,NSString *)=^NSString *(NSString *row,NSString *group){return [NSString stringWithFormat:NSLocalizedString(@"%1$@ (%2$@)",nil),table(row),table(group)];};
    NSDictionary *expected=@{@"pdftex":field(@"catalog.typesetting.4.0.title",@"group.typesetting.4.title"),@"pdflatex":field(@"catalog.typesetting.4.1.title",@"group.typesetting.4.title"),
        @"tex":field(@"catalog.typesetting.5.0.title",@"group.typesetting.5.title"),@"latex":field(@"catalog.typesetting.5.1.title",@"group.typesetting.5.title"),
        @"personaltex":field(@"catalog.typesetting.6.0.title",@"group.typesetting.6.title"),@"personallatex":field(@"catalog.typesetting.6.1.title",@"group.typesetting.6.title"),
        @"bibtex":table(@"catalog.typesetting.8.1.title"),@"makeindex":table(@"catalog.typesetting.8.2.title"),@"metapost":table(@"catalog.typesetting.8.3.title")};
    for(NSString *key in expected)Check([meanings[key] isEqual:expected[key]],[NSString stringWithFormat:@"%@ runs the command of %@, not %@",key,expected[key],meanings[key]]);
    NSString *typesetting=[NSString stringWithFormat:NSLocalizedString(@"%1$@ › %2$@",nil),NSLocalizedString(@"Settings",nil),table(@"typesetting")];
    Check([all containsString:@"% !TEX TS-program = lualatex"] && [all containsString:typesetting] && [all containsString:@"Engines"] && [all containsString:@"% !TEX root"] && [all containsString:@"20"]
          && ![all containsString:@"Set Typesetting Program"] && ![all containsString:@"uplatex"] && ![all containsString:@"% !TEX program"]
          && ![all containsString:@"toolbar"] && ![all containsString:@"ツールバー"] && ![all containsString:@"run the commands"] && ![all containsString:@"のコマンドが動きます"],
          [NSString stringWithFormat:@"The info has the example line, where the fields and engine files are, and root files, and no macro, unknown name, other form, toolbar claim or claim of the command run:\n%@",all]);
    // The popover: one view for each line, the names in one grid, each text whole in both appearances.
    NSViewController *controller=[owner programLineInfoController];
    NSStackView *content=(NSStackView *)controller.view;
    Check([content.identifier isEqual:@"settings.program-line-info.content"] && content.edgeInsets.left>=16 && content.edgeInsets.right>=16,@"The popover keeps its margins");
    NSMutableArray<NSGridView *> *grids=[NSMutableArray array];NSUInteger lines=0;
    for(NSView *view in content.arrangedSubviews){if([view isKindOfClass:NSGridView.class])[grids addObject:(NSGridView *)view];
        if([view isKindOfClass:NSBox.class] && ((NSBox *)view).boxType==NSBoxSeparator)lines++;}
    Check(grids.count==2 && lines==separators && content.arrangedSubviews.count==items.count-names.count+grids.count && grids[0].numberOfRows==9 && grids[1].numberOfRows==4
          && [grids[0].identifier isEqual:@"settings.program-line-info.names"] && [grids[1].identifier isEqual:@"settings.program-line-info.names"],
          [NSString stringWithFormat:@"The built-in names and the engine files each make one grid, with a line before each part: %lu views",(unsigned long)content.arrangedSubviews.count]);
    NSWindow *host=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,600,900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    host.releasedWhenClosed=NO;
    for(NSAppearanceName appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
        host.appearance=[NSAppearance appearanceNamed:appearance];
        NSViewController *shown=[owner programLineInfoController];NSStackView *view=(NSStackView *)shown.view;
        host.contentView=[[NSView alloc] initWithFrame:NSMakeRect(0,0,600,900)];
        [host.contentView addSubview:view];view.frame=(NSRect){NSZeroPoint,shown.preferredContentSize};[host.contentView layoutSubtreeIfNeeded];
        Check(shown.preferredContentSize.width>=440+32 && shown.preferredContentSize.width<=480 && shown.preferredContentSize.height>=view.fittingSize.height && shown.preferredContentSize.height<=760,[NSString stringWithFormat:@"The popover fits on a small screen: %@",NSStringFromSize(shown.preferredContentSize)]);
        NSRect infoInWindow=[info convertRect:info.bounds toView:nil];
        Check(NSMinY(infoInWindow)-13-shown.preferredContentSize.height>=0,[NSString stringWithFormat:@"%@: the popover, %@ below its arrow, stays within the Settings window, %.0f points below the button",appearance,NSStringFromSize(shown.preferredContentSize),NSMinY(infoInWindow)]);
        NSMutableArray<NSView *> *pending=[NSMutableArray arrayWithObject:view];NSUInteger labels=0;
        while(pending.count){NSView *v=pending.lastObject;[pending removeLastObject];[pending addObjectsFromArray:v.subviews];
            if(![v isKindOfClass:NSTextField.class])continue;
            NSTextField *label=(NSTextField *)v;labels++;
            NSRect frame=[view convertRect:[label alignmentRectForFrame:label.frame] fromView:label.superview];
            NSSize needed=[label.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(label.bounds),CGFLOAT_MAX)];
            Check(NSWidth(label.bounds)>0 && needed.height<=NSHeight(label.bounds)+0.5 && (label.cell.wraps || ceil([label.attributedStringValue size].width)<=ceil(NSWidth(label.bounds))+1)
                  && NSMinX(frame)>=content.edgeInsets.left-0.5 && NSMaxX(frame)<=NSWidth(view.bounds)-content.edgeInsets.right+0.5 && NSMinY(frame)>=0 && NSMaxY(frame)<=NSHeight(view.bounds),
                  [NSString stringWithFormat:@"%@ shows “%@” whole: %@ (bounds %@) in %@, needs %@",appearance,label.stringValue,NSStringFromRect(frame),NSStringFromRect(label.bounds),NSStringFromSize(view.bounds.size),NSStringFromSize(needed)]);
            NSColor *color=label.textColor;
            Check([color isEqual:NSColor.labelColor] || [color isEqual:NSColor.secondaryLabelColor],@"Text in the popover takes the colors of the appearance");
        }
        Check([view.arrangedSubviews.lastObject isKindOfClass:NSTextField.class] && [[(NSTextField *)view.arrangedSubviews.lastObject stringValue] containsString:@"%\u00A0!\u2060TEX root"]
              && [[(NSTextField *)view.arrangedSubviews.lastObject stringValue] containsString:@"%\u00A0!\u2060TEX TS-\u2060program"],@"A line break never parts % !TEX or TS-program in a paragraph");
        for(NSView *v in view.arrangedSubviews)if([v isKindOfClass:NSBox.class])
            Check(fabs(NSWidth(v.frame)-(NSWidth(view.bounds)-content.edgeInsets.left-content.edgeInsets.right))<1,[NSString stringWithFormat:@"%@: a separator spans the text: %@",appearance,NSStringFromRect(v.frame)]);
        Check(labels==items.count-separators+names.count,[NSString stringWithFormat:@"Every line and every name is a label: %lu",(unsigned long)labels]);
        [view removeFromSuperview];
    }
    [host close];
}
static void CheckOwnerEngineFile(TSPreferences *owner, TSSettingsWindowController *shell) {
    NSFileManager *files=NSFileManager.defaultManager;
    NSString *savedEnginePath=EnginePath;
    NSString *engines=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"texshop-engine-files-%d",getpid()]];
    [files removeItemAtPath:engines error:NULL];
    [files createDirectoryAtPath:[engines stringByAppendingPathComponent:@"Folder.engine"] withIntermediateDirectories:YES attributes:nil error:NULL];
    for(NSString *file in @[@"XeLaTeX.engine",@"lualatex.ENGINE",@"pdflatexmk.engine",@"notes.txt"])
        [@"" writeToFile:[engines stringByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    EnginePath=engines;
    [TSIsolatedAppKitDefaults removeObjectForKey:DefaultEngineKey];
    [TSIsolatedAppKitDefaults setInteger:1 forKey:DefaultCommandKey];
    [shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
    [owner refreshTypesettingSettingsFromDefaults:TSIsolatedAppKitDefaults];
    NSPopUpButton *engineFile=[owner valueForKey:@"defaultEnginePopup"];
    NSArray *(^titles)(void)=^NSArray *{NSMutableArray *list=[NSMutableArray array];for(NSMenuItem *item in engineFile.itemArray)[list addObject:item.isSeparatorItem?@"-":item.title];return list;};
    Check([titles() isEqual:@[@"lualatex",@"pdflatexmk",@"XeLaTeX"]],@"Engine File lists the engine files of the folder in the toolbar's order");
    Check([[TSIsolatedAppKitDefaults stringForKey:DefaultEngineKey] isEqual:@"LuaLaTeX"] && [engineFile.titleOfSelectedItem isEqual:@"lualatex"],@"The factory engine file is LuaLaTeX, found in any case");
    Check(!engineFile.enabled,@"Engine File is dimmed unless the engine file is chosen above");
    NSButton *edit=[owner valueForKey:@"editEnginesButton"];
    Check(edit.enabled && [edit.identifier isEqual:@"settings.default-engine-edit"] && edit.action==@selector(openEnginesFolder:) && edit.superview==engineFile.superview,@"Edit Engine List stays available beside Engine File");
    NSMatrix *command=[owner valueForKey:@"defaultCommandMatrix"];
    Check([[command.cells valueForKey:@"tag"] isEqual:@[@0,@1,@2]] && [[command.cells.firstObject title] isEqual:@"plain TeX"],@"plain TeX comes first, then LaTeX, then the engine file");
    // The menu shows the choices in that order and keeps each stored value with its choice.
    NSPopUpButton *choice=(NSPopUpButton *)Find([shell viewForCategoryIdentifier:TSSettingsCategoryTypesetting],@"choice.settings.181");
    NSArray *choiceTitles=[command.cells valueForKey:@"title"];
    Check([choice isKindOfClass:NSPopUpButton.class] && [[choice.itemArray valueForKey:@"title"] isEqual:choiceTitles] && [[choice.itemArray valueForKey:@"tag"] isEqual:@[@0,@1,@2]],@"The menu lists plain TeX, LaTeX and the engine file with their stored values");
    [TSIsolatedAppKitDefaults removeObjectForKey:DefaultCommandKey];
    [owner refreshTypesettingSettingsFromDefaults:TSIsolatedAppKitDefaults];
    Check([TSIsolatedAppKitDefaults integerForKey:DefaultCommandKey]==1 && choice.selectedTag==1 && [choice.titleOfSelectedItem isEqual:choiceTitles[1]],@"New documents are typeset with LaTeX by default");
    for(NSInteger stored=0;stored<3;stored++){
        [TSIsolatedAppKitDefaults setInteger:stored forKey:DefaultCommandKey];
        [owner refreshTypesettingSettingsFromDefaults:TSIsolatedAppKitDefaults];
        Check(choice.selectedTag==stored && [choice.titleOfSelectedItem isEqual:choiceTitles[(NSUInteger)stored]] && command.selectedCell.tag==stored,[NSString stringWithFormat:@"A stored %ld shows its own choice",(long)stored]);
    }
    for(NSInteger index=2;index>=0;index--){
        [choice selectItemAtIndex:index];[choice sendAction:choice.action to:choice.target];
        Check([TSIsolatedAppKitDefaults integerForKey:DefaultCommandKey]==[choice itemAtIndex:index].tag,[NSString stringWithFormat:@"Choosing %@ stores its value",[choice itemAtIndex:index].title]);
    }
    [TSIsolatedAppKitDefaults setInteger:1 forKey:DefaultCommandKey];
    [owner refreshTypesettingSettingsFromDefaults:TSIsolatedAppKitDefaults];
    [command selectCellWithTag:2];[owner defaultProgramChanged:command];
    Check(engineFile.enabled && [TSIsolatedAppKitDefaults integerForKey:DefaultCommandKey]==2,@"Choosing the engine file enables Engine File");
    Check([[TSIsolatedAppKitDefaults objectForKey:DefaultEngineKey] isEqual:@"lualatex"],@"Choosing the engine file stores the engine file shown");
    [engineFile selectItemWithTitle:@"XeLaTeX"];[owner defaultEngineChosen:engineFile];
    Check([[TSIsolatedAppKitDefaults stringForKey:DefaultEngineKey] isEqual:@"XeLaTeX"],@"Choosing in Engine File stores the file name");
    [files removeItemAtPath:[engines stringByAppendingPathComponent:@"XeLaTeX.engine"] error:NULL];
    [@"" writeToFile:[engines stringByAppendingPathComponent:@"Added.engine"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [owner menuNeedsUpdate:engineFile.menu];
    NSString *missing=[NSString stringWithFormat:NSLocalizedString(@"%@ (Not Found)",nil),@"XeLaTeX"];
    Check([titles() isEqual:@[missing,@"-",@"Added",@"lualatex",@"pdflatexmk"]] && [engineFile.titleOfSelectedItem isEqual:missing],@"The list follows the folder, and a missing engine file stays shown");
    Check([[TSIsolatedAppKitDefaults stringForKey:DefaultEngineKey] isEqual:@"XeLaTeX"],@"Refreshing the list does not change the setting");
    [engineFile selectItemWithTitle:@"Added"];[owner defaultEngineChosen:engineFile];
    Check([[TSIsolatedAppKitDefaults stringForKey:DefaultEngineKey] isEqual:@"Added"] && [titles() isEqual:@[@"Added",@"lualatex",@"pdflatexmk"]],@"Choosing another engine file drops the missing one");
    Method open=class_getInstanceMethod(NSWorkspace.class,@selector(openURL:));
    IMP original=method_setImplementation(open,(IMP)OwnerOpenURL);
    [files removeItemAtPath:engines error:NULL];ownerOpenedURL=nil;
    [owner openEnginesFolder:edit];
    method_setImplementation(open,original);
    BOOL isFolder=NO;
    Check([ownerOpenedURL.path isEqual:engines] && [files fileExistsAtPath:engines isDirectory:&isFolder] && isFolder,@"Edit Engine List opens the Engines folder, made again if it was removed");
    [command selectCellWithTag:1];[owner defaultProgramChanged:command];
    Check(!engineFile.enabled && [[TSIsolatedAppKitDefaults stringForKey:DefaultEngineKey] isEqual:@"Added"],@"Going back to LaTeX dims Engine File and keeps its choice");
    [files removeItemAtPath:engines error:NULL];
    EnginePath=savedEnginePath;
}
static void CheckOwnerEditing(TSPreferences *owner, TSSettingsWindowController *shell) {
    Method alertMethod = class_getInstanceMethod(NSAlert.class, @selector(beginSheetModalForWindow:completionHandler:));
    IMP originalAlert = method_setImplementation(alertMethod, (IMP)CaptureOwnerAlert);
    Method sheetMethod = class_getInstanceMethod(NSWindow.class, @selector(beginSheet:completionHandler:));
    IMP originalSheet = method_setImplementation(sheetMethod, (IMP)CaptureOwnerSheet);
    NSArray *contract=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[fixture URLForResource:@"SettingsInputRules" withExtension:@"json"]] options:0 error:NULL];
    NSMapTable *rules=[owner valueForKey:@"inputRules"];
    Check(contract.count==19 && rules.count==contract.count,@"All nineteen independent input rules are installed");
    for(NSDictionary *entry in contract){
        NSTextField *field=[owner valueForKey:entry[@"outlet"]];TSPreferenceInput *rule=[rules objectForKey:field];
        Check(rule && [rule.key isEqual:entry[@"key"]] && rule.kind==[entry[@"kind"]integerValue] && rule.minimum==[entry[@"minimum"]doubleValue] && rule.maximum==[entry[@"maximum"]doubleValue] && rule.allowsEmpty==[entry[@"allowsEmpty"]boolValue] && rule.restoresDefaultWhenEmpty==[entry[@"restoresDefault"]boolValue],[NSString stringWithFormat:@"Independent rule contract for %@",entry[@"outlet"]]);
        Check((entry[@"notification"]==NSNull.null && rule.notification==nil) || [rule.notification isEqual:entry[@"notification"]], [NSString stringWithFormat:@"Input notification contract for %@",entry[@"outlet"]]);
        if(rule.kind==TSPreferenceInputInteger){
            NSNumberFormatter *formatter=(NSNumberFormatter *)field.formatter;
            Check(field.delegate==owner && [formatter isKindOfClass:TSIntegerInputFormatter.class] && formatter.minimum.doubleValue==rule.minimum && formatter.maximum.doubleValue==rule.maximum,[NSString stringWithFormat:@"%@ keeps typing to digits and carries its range",entry[@"outlet"]]);
        }else Check(field.delegate==owner && field.formatter==nil,@"Original formatters cannot bypass the unified input validator");
    }
    NSDictionary *saved = [TSIsolatedAppKitDefaults.values copy];
    [shell beginSession];
    [shell selectCategoryIdentifier:TSSettingsCategoryEditor];
    NSTextField *tabs = [owner valueForKey:@"tabIndentField"];
    NSTextField *gs = [owner valueForKey:@"gsBinPathField"];
    [TSIsolatedAppKitDefaults setObject:@"" forKey:GSBinPath];
    __block NSUInteger tabNotifications=0;
    id tabObserver=[NSNotificationCenter.defaultCenter addObserverForName:DocumentFontChangedNotification object:owner queue:nil usingBlock:^(NSNotification *n){tabNotifications++;Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==20,@"Tab width is stored before notifying documents");}];
    EditOwnerField(owner, tabs, @"20");
    Check([shell selectCategoryIdentifier:TSSettingsCategoryTypesetting], @"Navigation commits tab width through the field editor");
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey] == 20 && tabNotifications==1, @"Tab width commits and notifies documents once");
    [NSNotificationCenter.defaultCenter removeObserver:tabObserver];
    [gs selectText:nil];
    Check(gs.currentEditor != nil && [gs.currentEditor.string isEqual:@""], @"Focus enters the untouched empty GS field");
    NSDictionary *beforeFocus = [TSIsolatedAppKitDefaults dictionaryRepresentation];
    NSUInteger alerts = ownerAlertCount;
    Check([shell selectCategoryIdentifier:TSSettingsCategoryGeneral], @"Untouched GS focus permits navigation");
    NSMutableDictionary *actual = [[TSIsolatedAppKitDefaults dictionaryRepresentation] mutableCopy];
    NSMutableDictionary *expected = [beforeFocus mutableCopy];
    [actual removeObjectForKey:TSSettingsSelectedCategoryKey]; [expected removeObjectForKey:TSSettingsSelectedCategoryKey];
    Check(ownerAlertCount == alerts && [actual isEqual:expected], @"Untouched focus causes no warning or value write");
    [shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
    EditOwnerField(owner, gs, @"");
    Check(![shell selectCategoryIdentifier:TSSettingsCategoryGeneral], @"Edited empty GS blocks navigation");
    Check(ownerAlertCount == alerts + 1, @"Invalid edit presents exactly one warning");
    Check(![shell selectCategoryIdentifier:TSSettingsCategoryGeneral] && ownerAlertCount == alerts + 1, @"Repeated navigation does not stack warnings");
    FinishOwnerAlert(NSAlertSecondButtonReturn);
    Check([gs.stringValue isEqual:@""] && [gs.currentEditor.string isEqual:@""], @"Restore uses this field's empty value, never the prior tab width");
    Check([shell selectCategoryIdentifier:TSSettingsCategoryGeneral], @"Navigation succeeds after restoring the field");
    [shell selectCategoryIdentifier:TSSettingsCategoryEditor];
    EditOwnerField(owner, tabs, @"99");
    Check([owner windowShouldClose:shell.window], @"Closing validates the current field");
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey] == 50 && [tabs.stringValue isEqual:@"50"], @"Close clamps 99 to 50");
    EditOwnerField(owner, tabs, @"invalid");
    alerts = ownerAlertCount;
    Check(![owner windowShouldClose:shell.window] && ownerAlertCount == alerts + 1, @"Invalid text prevents close and warns once");
    FinishOwnerAlert(NSAlertFirstButtonReturn);
    Check(tabs.currentEditor != nil && [tabs.currentEditor.string isEqual:@"invalid"], @"Continue Editing preserves the invalid input");
    Check(![owner windowShouldClose:shell.window], @"Continue Editing does not make invalid input valid");
    FinishOwnerAlert(NSAlertSecondButtonReturn);
    Check([owner windowShouldClose:shell.window], @"Restored input permits close");
    [shell selectCategoryIdentifier:TSSettingsCategoryEditor];
    EditOwnerField(owner,tabs,@"nonsense");
    // Choosing a profile in the menu asks at once, through the menu's own action; there is no Apply button.
    NSPopUpButton *profileChoice=[owner valueForKey:@"engineProfilePopup"];
    Check(profileChoice.target==owner && profileChoice.action==@selector(applyEngineProfile:),@"The profile menu asks when a profile is chosen");
    void (^chooseProfile)(TSEngineProfile)=^(TSEngineProfile profile){[profileChoice selectItemWithTag:profile];[profileChoice sendAction:profileChoice.action to:profileChoice.target];};
    alerts=ownerAlertCount;chooseProfile(TSEngineProfileUpLaTeXDvipdfmx);
    Check(ownerAlertCount==alerts+1 && [[owner valueForKey:@"inputErrorPresented"]boolValue],@"Profile selection validates an edit before showing its confirmation");
    FinishOwnerAlert(NSAlertSecondButtonReturn);
    TSEngineProfile shownBefore=TSEngineProfileMatchingSettings(TSIsolatedAppKitDefaults,NULL);
    Check(profileChoice.selectedTag==shownBefore && shownBefore!=TSEngineProfileUpLaTeXDvipdfmx,@"An edit that cannot be committed puts the menu back");
    // A setting in use that already has the profile's value, though the factory one does not: its row is not marked.
    NSString *metaPostBefore=[TSIsolatedAppKitDefaults.values[MetaPostEngineKey] copy];
    [TSIsolatedAppKitDefaults setObject:@" upmpost" forKey:MetaPostEngineKey];
    EditOwnerField(owner,tabs,@"22");alerts=ownerAlertCount;chooseProfile(TSEngineProfileUpLaTeXDvipdfmx);
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==22 && ownerAlertCount==alerts+1 && ![[owner valueForKey:@"inputErrorPresented"]boolValue],@"Valid edit commits before profile confirmation");
    // The sheet is a window of its own on the Settings window, with the list, the latexmk choice, OK and Cancel.
    NSView *(^sheetView)(NSString *)=^NSView *(NSString *identifier){return Find(capturedOwnerSheet.contentView,identifier);};
    NSButton *(^sheetOK)(void)=^NSButton *{return (NSButton *)sheetView(@"settings.engine-profile-ok");};
    NSSegmentedControl *(^sheetLatexmk)(void)=^NSSegmentedControl *{return (NSSegmentedControl *)sheetView(@"settings.engine-profile-latexmk");};
    void (^chooseLatexmk)(NSInteger)=^(NSInteger segment){NSSegmentedControl *c=sheetLatexmk();c.selectedSegment=segment;[c sendAction:c.action to:c.target];};
    Check(capturedOwnerSheetParent==shell.window && [[(NSTextField *)sheetView(@"settings.engine-profile-question") stringValue] containsString:@"upLaTeX + dvipdfmx"],@"Profile confirmation is a sheet on Settings that names the profile");
    Check([sheetOK().keyEquivalent isEqual:@"\r"] && capturedOwnerSheet.defaultButtonCell==sheetOK().cell && [[(NSButton *)sheetView(@"settings.engine-profile-cancel") keyEquivalent] isEqual:@"\e"],@"Profile confirmation applies on Return and reserves Escape for Cancel");
    NSSegmentedControl *latexmk=sheetLatexmk();
    Check([latexmk isKindOfClass:NSSegmentedControl.class] && latexmk.enabled && latexmk.selectedSegment==(TSEngineProfileSettingsUseLatexmk(TSIsolatedAppKitDefaults)?1:0),@"The latexmk choice starts from the commands in use");
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"While the sheet asks, the menu shows the profile chosen");
    // The sheet lists what the profile sets, compared with the settings in use, and follows latexmk at once.
    NSView *profileList=sheetView(@"settings.engine-profile-list");
    NSGridView *(^listRows)(void)=^NSGridView *{return (NSGridView *)Find(profileList,@"settings.engine-profile-list.rows");};
    NSString *(^listValue)(NSInteger)=^NSString *(NSInteger row){return [[(NSTextField *)[listRows() cellAtColumnIndex:3 rowIndex:row].contentView stringValue] stringByReplacingOccurrencesOfString:@"\u2060" withString:@""];};
    BOOL (^listMarked)(NSInteger)=^BOOL(NSInteger row){return [[listRows() cellAtColumnIndex:2 rowIndex:row].contentView.identifier isEqual:@"settings.engine-profile-list.changes"] && [[listRows() cellAtColumnIndex:0 rowIndex:row].contentView isKindOfClass:NSButton.class];};
    NSDictionary *upValues=TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,latexmk.selectedSegment==1);
    Check(profileList!=nil && latexmk.target==profileList && listRows().numberOfRows==12,@"The sheet lists the twelve settings a Japanese profile sets, and latexmk belongs to the list");
    Check([listValue(2) isEqual:upValues[LatexGSCommandKey]] && [listValue(3) isEqual:@"kpsewhich -progname=uplatex"] && listMarked(3)==![[TSIsolatedAppKitDefaults stringForKey:KpsetoolKey] isEqual:@"kpsewhich -progname=uplatex"]
          && [listValue(6) isEqual:@"upmpost"] && !listMarked(6) && listMarked(5)==![[TSIsolatedAppKitDefaults stringForKey:MakeIndexEngineKey] isEqual:@"upmendex"],
          @"The list shows the profile's values and marks those that differ from the settings in use, not from the factory settings");
    NSInteger firstForm=latexmk.selectedSegment;
    chooseLatexmk(1-firstForm);
    Check([listValue(2) isEqual:TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,firstForm==0)[LatexGSCommandKey]] && ![listValue(2) isEqual:upValues[LatexGSCommandKey]],@"Choosing latexmk the other way replaces the LaTeX command in the list at once");
    chooseLatexmk(firstForm);
    Check([listValue(2) isEqual:upValues[LatexGSCommandKey]],@"Choosing latexmk back shows the first command again");
    if(metaPostBefore)[TSIsolatedAppKitDefaults setObject:metaPostBefore forKey:MetaPostEngineKey];else [TSIsolatedAppKitDefaults removeObjectForKey:MetaPostEngineKey];
    NSString *commandBefore=[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey];
    NSDictionary *valuesBefore=[TSIsolatedAppKitDefaults.values copy];
    FinishOwnerAlert(NSModalResponseCancel);
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==22 && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:commandBefore],@"Cancelling the profile preserves the committed edit");
    Check([TSIsolatedAppKitDefaults.values isEqual:valuesBefore],@"Cancel changes no setting");
    Check(profileChoice.selectedTag==shownBefore && [profileChoice.titleOfSelectedItem isEqual:(shownBefore==TSEngineProfileNone?NSLocalizedString(@"Custom",@""):TSEngineProfileTitle(shownBefore))],[NSString stringWithFormat:@"Cancel shows the earlier choice again: %@",profileChoice.titleOfSelectedItem]);
    // Applying a confirmed profile ends the field editor; a later focus change
    // cannot write its prior text over the profile's value.
    [shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
    NSTextField *latexGS=[owner valueForKey:@"latexGSCommandTextField"];
    NSString *texPath=[TSIsolatedAppKitDefaults stringForKey:TetexBinPath],*gsPath=[TSIsolatedAppKitDefaults stringForKey:GSBinPath];
    EditOwnerField(owner,latexGS,@"typed-command");alerts=ownerAlertCount;chooseProfile(TSEngineProfileUpLaTeXDvipdfmx);
    Check(ownerAlertCount==alerts+1,@"The profile sheet comes after the commit");
    // While the sheet waits, the change notices of the commit, and of an owned setting changed elsewhere, leave the
    // chosen profile in the menu.
    for(int i=0;i<5;i++)[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,[NSString stringWithFormat:@"While the sheet waits, the menu keeps the profile chosen after the commit: %@",profileChoice.titleOfSelectedItem]);
    NSString *indexBefore=[TSIsolatedAppKitDefaults stringForKey:MakeIndexEngineKey];
    [TSIsolatedAppKitDefaults setObject:@"elsewhere" forKey:MakeIndexEngineKey];
    for(int i=0;i<5;i++)[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"While the sheet waits, a setting changed elsewhere leaves the profile chosen in the menu");
    if(indexBefore)[TSIsolatedAppKitDefaults setObject:indexBefore forKey:MakeIndexEngineKey];else [TSIsolatedAppKitDefaults removeObjectForKey:MakeIndexEngineKey];
    // Chosen as the user chooses it, so that the list follows.
    chooseLatexmk(1);
    FinishOwnerAlert(NSModalResponseOK);
    NSString *profileCommand=TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,YES)[LatexGSCommandKey];
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:profileCommand] && latexGS.currentEditor==nil && [latexGS.stringValue isEqual:profileCommand],@"Profile application releases the pre-application editor");
    Check([[TSIsolatedAppKitDefaults stringForKey:TetexBinPath] ?: @"" isEqual:texPath ?: @""] && [[TSIsolatedAppKitDefaults stringForKey:GSBinPath] ?: @"" isEqual:gsPath ?: @""],@"Applying a profile leaves the paths to Detect Paths");
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx && [TSIsolatedAppKitDefaults integerForKey:tabsKey]==22,@"The applied profile is shown and other settings stay");
    // A Japanese profile turns key bindings on; turned off afterwards, they leave the profile in the menu.
    Check([TSIsolatedAppKitDefaults boolForKey:AutoCompleteEnabledKey],@"A Japanese profile turns key bindings on");
    [TSIsolatedAppKitDefaults setBool:NO forKey:AutoCompleteEnabledKey];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [owner performSelector:NSSelectorFromString(@"refreshEngineProfileFromDefaults:") withObject:TSIsolatedAppKitDefaults];
#pragma clang diagnostic pop
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"Key bindings turned off after a Japanese profile leave the profile in the menu");
    [TSIsolatedAppKitDefaults setBool:YES forKey:AutoCompleteEnabledKey];
    [shell selectCategoryIdentifier:TSSettingsCategoryGeneral];
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:profileCommand],@"Later navigation cannot restore the pre-profile text");
    // A value turned off in the list keeps the setting in use; the others are written, and the menu shows Custom at once.
    alerts=ownerAlertCount;chooseProfile(TSEngineProfilePLaTeXDvipdfmx);
    Check(ownerAlertCount==alerts+1,@"Choosing pLaTeX + dvipdfmx asks");
    NSGridView *pRows=(NSGridView *)Find(sheetView(@"settings.engine-profile-list"),@"settings.engine-profile-list.rows");
    NSButton *indexBox=(NSButton *)[pRows cellAtColumnIndex:0 rowIndex:5].contentView;
    Check([indexBox isKindOfClass:NSButton.class] && indexBox.state==NSControlStateValueOn && [indexBox.accessibilityLabel length]>0,@"The index command, which changes, has its checkbox, on, named for VoiceOver");
    [indexBox performClick:nil];
    Check(sheetOK().enabled,@"OK stays available while some value is set");
    FinishOwnerAlert(NSModalResponseOK);
    Check([[TSIsolatedAppKitDefaults stringForKey:MakeIndexEngineKey] isEqual:@"upmendex"] && [[TSIsolatedAppKitDefaults stringForKey:BibTeXengineKey] isEqual:@"pbibtex"] && [TSIsolatedAppKitDefaults boolForKey:ptexUtfOutputEnabledKey],
          @"OK writes the values that are on and keeps the one turned off");
    Check(profileChoice.selectedTag==TSEngineProfileNone && [profileChoice.titleOfSelectedItem isEqual:NSLocalizedString(@"Custom",@"")],[NSString stringWithFormat:@"With a value turned off, the menu shows Custom at once: %@",profileChoice.titleOfSelectedItem]);
    // With every value that changes turned off, OK cannot be chosen; one turned on again brings it back.
    alerts=ownerAlertCount;chooseProfile(TSEngineProfileUpLaTeXDvipdfmx);
    NSGridView *uRows=(NSGridView *)Find(sheetView(@"settings.engine-profile-list"),@"settings.engine-profile-list.rows");
    NSButton *lastBox=nil;
    for(NSInteger r=0;r<uRows.numberOfRows;r++){NSView *box=[uRows cellAtColumnIndex:0 rowIndex:r].contentView;if([box isKindOfClass:NSButton.class]){lastBox=(NSButton *)box;[lastBox performClick:nil];}}
    Check(lastBox!=nil && !sheetOK().enabled,@"OK cannot be chosen with every value turned off");
    [lastBox performClick:nil];
    Check(sheetOK().enabled,@"OK comes back when a value is turned on again");
    FinishOwnerAlert(NSModalResponseCancel);
    // Back to upLaTeX + dvipdfmx with latexmk, in full.
    alerts=ownerAlertCount;chooseProfile(TSEngineProfileUpLaTeXDvipdfmx);
    chooseLatexmk(1);
    FinishOwnerAlert(NSModalResponseOK);
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:profileCommand],@"Applying in full shows the profile again");
    // The kpsewhich command of the profile is written and shown in its field of Settings > Typesetting.
    NSTextField *kpsewhichField=[owner valueForKey:@"kpsetoolField"];
    Check([[TSIsolatedAppKitDefaults stringForKey:KpsetoolKey] isEqual:@"kpsewhich -progname=uplatex"] && [kpsewhichField.stringValue isEqual:@"kpsewhich -progname=uplatex"] && [kpsewhichField.placeholderString isEqual:@"kpsewhich -progname=latex"],
          [NSString stringWithFormat:@"The profile writes its kpsewhich command, shown in Settings: %@ / %@",kpsewhichField.stringValue,kpsewhichField.placeholderString]);
    // With a value turned off, the menu shows Custom even when the settings left happen to be those of another profile:
    // LuaLaTeX (Japanese), then a MetaPost command of one's own, then LuaLaTeX keeping the BibTeX engine and the index
    // program leaves exactly the settings of LuaLaTeX (Japanese).
    void (^spin)(void)=^{for(int i=0;i<5;i++)[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];};
    chooseProfile(TSEngineProfileLuaLaTeXJapanese);chooseLatexmk(0);FinishOwnerAlert(NSModalResponseOK);spin();
    [TSIsolatedAppKitDefaults setObject:@"custom-metapost" forKey:MetaPostEngineKey];spin();
    chooseProfile(TSEngineProfileLuaLaTeX);chooseLatexmk(0);
    NSGridView *lRows=(NSGridView *)Find(sheetView(@"settings.engine-profile-list"),@"settings.engine-profile-list.rows");
    for(NSInteger r=4;r<6;r++){NSButton *box=(NSButton *)[lRows cellAtColumnIndex:0 rowIndex:r].contentView;Check([box isKindOfClass:NSButton.class],@"The BibTeX engine and the index program change, each with its checkbox");[box performClick:nil];}
    FinishOwnerAlert(NSModalResponseOK);
    Check([[TSIsolatedAppKitDefaults stringForKey:MetaPostEngineKey] isEqual:@"mpost"] && [[TSIsolatedAppKitDefaults stringForKey:MakeIndexEngineKey] isEqual:@"upmendex"] && TSEngineProfileMatchingSettings(TSIsolatedAppKitDefaults,NULL)==TSEngineProfileLuaLaTeXJapanese,
          @"The settings left are those of LuaLaTeX (Japanese)");
    Check(profileChoice.selectedTag==TSEngineProfileNone && [profileChoice.titleOfSelectedItem isEqual:NSLocalizedString(@"Custom",@"")],[NSString stringWithFormat:@"With a value turned off, the menu shows Custom, not another profile: %@",profileChoice.titleOfSelectedItem]);
    spin();
    Check(profileChoice.selectedTag==TSEngineProfileNone,@"The change notices of the profile leave Custom in the menu");
    [TSIsolatedAppKitDefaults setObject:@"other" forKey:MetaPostEngineKey];spin();
    [TSIsolatedAppKitDefaults setObject:@"mpost" forKey:MetaPostEngineKey];spin();
    Check(profileChoice.selectedTag==TSEngineProfileLuaLaTeXJapanese,[NSString stringWithFormat:@"Once a setting changes again, the menu follows the settings: %@",profileChoice.titleOfSelectedItem]);
    chooseProfile(TSEngineProfileUpLaTeXDvipdfmx);chooseLatexmk(1);FinishOwnerAlert(NSModalResponseOK);
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"Applying in full shows the profile again");
    CheckOwnerEngineFile(owner,shell);
    CheckOwnerAlternateEngine(owner,shell);
    CheckOwnerProgramLineInfo(owner,shell);
    // Whole-number fields: digits only while typing, and a stepper beside each.
    [shell selectCategoryIdentifier:TSSettingsCategoryEditor];
    [shell.window.contentView layoutSubtreeIfNeeded];
    NSView *editorPane=[shell viewForCategoryIdentifier:TSSettingsCategoryEditor];
    for(NSString *outlet in @[@"tabIndentField",@"firstParagraphIndentField",@"remainingParagraphIndentField",@"interlineSpacingField"]){
        NSTextField *field=[owner valueForKey:outlet];
        NSStepper *stepper=(NSStepper *)Find(editorPane,[field.identifier stringByAppendingString:@".stepper"]);
        Check([stepper isKindOfClass:NSStepper.class] && stepper.superview==field.superview && !stepper.hiddenOrHasHiddenAncestor && NSWidth(stepper.frame)>0 && NSMinX(stepper.frame)>=NSMaxX(field.frame) && [stepper.accessibilityLabel isEqual:field.accessibilityLabel],[NSString stringWithFormat:@"%@ has a stepper right beside it",outlet]);
    }
    for(NSString *outlet in @[@"magTextField",@"gsBinPathField"]){
        NSTextField *field=[owner valueForKey:outlet];
        Check(Find(field.superview,[field.identifier stringByAppendingString:@".stepper"])==nil,[NSString stringWithFormat:@"%@ has no stepper",outlet]);
    }
    NSFormatter *digits=tabs.formatter;NSString *partial=@"12";NSRange selection=NSMakeRange(2,0);
    Check([digits isPartialStringValid:&partial proposedSelectedRange:&selection originalString:@"1" originalSelectedRange:NSMakeRange(1,0) errorDescription:NULL] && [partial isEqual:@"12"],@"Digits can be typed");
    partial=@"";Check([digits isPartialStringValid:&partial proposedSelectedRange:&selection originalString:@"1" originalSelectedRange:NSMakeRange(1,0) errorDescription:NULL],@"The field can be emptied while typing");
    for(NSString *bad in @[@"1.5",@"1,5",@"-1",@"+1",@"a",@"1 ",@"\u0661"]){
        partial=bad;
        Check(![digits isPartialStringValid:&partial proposedSelectedRange:&selection originalString:@"1" originalSelectedRange:NSMakeRange(1,0) errorDescription:NULL] && [partial isEqual:bad],[NSString stringWithFormat:@"Typing %@ is refused without changing the entry",bad]);
    }
    partial=@"\uFF11\uFF12";
    Check(![digits isPartialStringValid:&partial proposedSelectedRange:&selection originalString:@"" originalSelectedRange:NSMakeRange(0,0) errorDescription:NULL] && [partial isEqual:@"12"] && selection.location==2,@"Full-width digits become ASCII digits");
    id object=nil;
    Check([digits getObjectValue:&object forString:@"bad" errorDescription:NULL] && [object isEqual:@"bad"],@"Text at the end of editing is left to the common validator");
    NSStepper *tabStepper=(NSStepper *)Find(editorPane,[tabs.identifier stringByAppendingString:@".stepper"]);
    __block NSUInteger stepNotes=0;
    id stepObserver=[NSNotificationCenter.defaultCenter addObserverForName:DocumentFontChangedNotification object:owner queue:nil usingBlock:^(NSNotification *n){stepNotes++;}];
    void (^step)(NSInteger)=^(NSInteger direction){tabStepper.integerValue=1+direction;[tabStepper sendAction:tabStepper.action to:tabStepper.target];};
    [TSIsolatedAppKitDefaults setInteger:10 forKey:tabsKey];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
    step(1);
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==11 && [tabs.stringValue isEqual:@"11"] && stepNotes==1 && tabStepper.integerValue==1,@"Stepper up stores one more, shows it and notifies documents once");
    step(-1);
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==10 && [tabs.stringValue isEqual:@"10"] && stepNotes==2,@"Stepper down stores one less");
    [TSIsolatedAppKitDefaults setInteger:50 forKey:tabsKey];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];stepNotes=0;
    step(1);
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==50 && stepNotes==0,@"Stepper stops at the maximum");
    [TSIsolatedAppKitDefaults setInteger:2 forKey:tabsKey];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
    step(-1);
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==2 && stepNotes==0,@"Stepper stops at the minimum");
    EditOwnerField(owner,tabs,@"7");step(1);
    Check([TSIsolatedAppKitDefaults integerForKey:tabsKey]==8 && [tabs.stringValue isEqual:@"8"] && tabs.currentEditor==nil,@"Stepper continues from the number being typed");
    EditOwnerField(owner,tabs,@"bad");alerts=ownerAlertCount;step(1);
    Check(ownerAlertCount==alerts+1 && [TSIsolatedAppKitDefaults integerForKey:tabsKey]==8,@"Stepper keeps the warning for an invalid entry");
    FinishOwnerAlert(NSAlertSecondButtonReturn);
    [shell.window makeFirstResponder:nil];
    [NSNotificationCenter.defaultCenter removeObserver:stepObserver];
    // Stored values outside the ranges are shown as the source windows apply them.
    NSTextField *spacing=[owner valueForKey:@"interlineSpacingField"];
    [TSIsolatedAppKitDefaults setDouble:45 forKey:SourceInterlineSpaceKey];
    [TSIsolatedAppKitDefaults setDouble:150 forKey:SourceHeadIndentKey];
    [TSIsolatedAppKitDefaults setDouble:2.7 forKey:SourceFirstLineHeadIndentKey];
    [TSIsolatedAppKitDefaults setInteger:0 forKey:tabsKey];
    [owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
    Check([spacing.stringValue isEqual:@"20"] && [[[owner valueForKey:@"remainingParagraphIndentField"] stringValue] isEqual:@"100"] && [[[owner valueForKey:@"firstParagraphIndentField"] stringValue] isEqual:@"2"] && [tabs.stringValue isEqual:@"2"],@"Out-of-range stored values are shown inside the ranges");
    Check([TSIsolatedAppKitDefaults doubleForKey:SourceInterlineSpaceKey]==45 && [TSIsolatedAppKitDefaults doubleForKey:SourceFirstLineHeadIndentKey]==2.7,@"Showing a stored value does not rewrite it");
    EditOwnerField(owner,spacing,@"");alerts=ownerAlertCount;
    Check(![owner windowShouldClose:shell.window] && ownerAlertCount==alerts+1,@"An empty interline spacing warns");
    FinishOwnerAlert(NSAlertSecondButtonReturn);
    Check([spacing.stringValue isEqual:@"20"] && [TSIsolatedAppKitDefaults doubleForKey:SourceInterlineSpaceKey]==45,@"Restoring an entry shows the stored value inside the range");
    [shell.window makeFirstResponder:nil];
    Check(TSStoredIntegerInRange(TSIsolatedAppKitDefaults,SourceInterlineSpaceKey,TSInterlineSpaceRange)==20 && TSStoredIntegerInRange(TSIsolatedAppKitDefaults,SourceFirstLineHeadIndentKey,TSParagraphIndentRange)==2 && TSIntegerInRange(45,TSInterlineSpaceRange)==20 && TSIntegerInRange(0,TSInterlineSpaceRange)==1 && TSIntegerInRange(-3,TSParagraphIndentRange)==0 && TSIntegerInRange(1,TSTabWidthRange)==2 && TSIntegerInRange(NAN,TSTabWidthRange)==2,@"Source windows use the same ranges as the fields");
    TSPreferenceInput *spacingRule=[rules objectForKey:[owner valueForKey:@"interlineSpacingField"]];
    Check(spacingRule.minimum==TSInterlineSpaceRange.minimum && spacingRule.maximum==TSInterlineSpaceRange.maximum,@"The interline field takes its range from the shared ranges");
    // kpsewhich and the HTML home page: emptying the field restores the default, which the empty field shows as its
    // placeholder; the default typed out is not stored either.
    for(NSArray *entry in @[@[@"kpsetoolField",KpsetoolKey,TSSettingsCategoryTypesetting],@[@"HtmlHomeField",HtmlHomeKey,TSSettingsCategoryPreview]]){
        NSTextField *field=[owner valueForKey:entry[0]];NSString *key=entry[1],*factoryValue=TSIsolatedAppKitDefaults.fallbacks[key];
        BOOL (^unset)(void)=^BOOL{return TSIsolatedAppKitDefaults.values[key]==nil && [TSIsolatedAppKitDefaults persistentDomainForName:[TSIsolatedAppKitDefaults applicationDomainName]][key]==nil;};
        [shell selectCategoryIdentifier:entry[2]];
        [TSIsolatedAppKitDefaults setObject:@"custom value" forKey:key];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
        Check(factoryValue.length>0 && [field.placeholderString isEqual:factoryValue] && [field.stringValue isEqual:@"custom value"],[NSString stringWithFormat:@"%@ shows the value set, with the default as its placeholder",key]);
        EditOwnerField(owner,field,@"  ");alerts=ownerAlertCount;[shell.window makeFirstResponder:nil];
        Check(ownerAlertCount==alerts && unset() && [[TSIsolatedAppKitDefaults stringForKey:key] isEqual:factoryValue] && field.stringValue.length==0 && field.currentEditor==nil,[NSString stringWithFormat:@"Emptying %@ restores its default without a warning and leaves the field empty",key]);
        [owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
        Check(field.stringValue.length==0 && [field.placeholderString isEqual:factoryValue],[NSString stringWithFormat:@"%@ stays empty, with its placeholder, when shown again",key]);
        EditOwnerField(owner,field,@"another value");[shell.window makeFirstResponder:nil];
        Check([TSIsolatedAppKitDefaults.values[key] isEqual:@"another value"] && [field.stringValue isEqual:@"another value"],[NSString stringWithFormat:@"%@ stores a value typed",key]);
        EditOwnerField(owner,field,factoryValue);[shell.window makeFirstResponder:nil];
        Check(unset() && field.stringValue.length==0,[NSString stringWithFormat:@"%@ does not store its default typed out",key]);
        for(NSString *stored in @[factoryValue,@""]){
            [TSIsolatedAppKitDefaults setObject:stored forKey:key];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
            Check(field.stringValue.length==0,[NSString stringWithFormat:@"%@ stored as %@ shows the empty field and its placeholder",key,stored]);
        }
        [TSIsolatedAppKitDefaults removeObjectForKey:key];
    }
    // Going from Settings to a document saves the field being typed in, as Return does, and the field stays in
    // editing; a value that cannot be saved is warned about when Settings is key again, not on a window not in front.
    void (^resignKey)(void)=^{[owner windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:shell.window]];};
    void (^becomeKey)(void)=^{[owner windowDidBecomeKey:[NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:shell.window]];};
    [shell selectCategoryIdentifier:TSSettingsCategoryTypesetting];
    NSTextField *script=[owner valueForKey:@"latexScriptCommandTextField"],*latex=[owner valueForKey:@"latexCommandTextField"];
    [TSIsolatedAppKitDefaults setObject:@"old-script" forKey:LatexScriptCommandKey];[owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
    EditOwnerField(owner,script,@"new-script --flag");script.currentEditor.selectedRange=NSMakeRange(3,2);
    alerts=ownerAlertCount;resignKey();
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexScriptCommandKey] isEqual:@"new-script --flag"] && ownerAlertCount==alerts,@"Leaving Settings saves the field being typed in without a warning");
    Check(script.currentEditor!=nil && [script.currentEditor.string isEqual:@"new-script --flag"] && NSEqualRanges(script.currentEditor.selectedRange,NSMakeRange(3,2)),@"The saved field stays in editing with its selection");
    becomeKey();
    Check(ownerAlertCount==alerts && script.currentEditor!=nil,@"Coming back to a saved field shows no warning");
    [script.currentEditor insertText:@"X"];[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:script]];
    resignKey();
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexScriptCommandKey] isEqual:@"newXcript --flag"],@"Typing on after coming back is saved on leaving again");
    [shell.window makeFirstResponder:nil];
    // A command typed by hand is saved with its consequences: the profile menu follows it.
    [owner applyEngineProfileValues:TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,YES)];
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"The menu shows the profile applied before leaving");
    EditOwnerField(owner,latexGS,@"my-latex-on-leaving");resignKey();
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:@"my-latex-on-leaving"] && TSEngineProfileMatchingSettings(TSIsolatedAppKitDefaults,NULL)!=TSEngineProfileUpLaTeXDvipdfmx && profileChoice.selectedTag==TSEngineProfileMatchingSettings(TSIsolatedAppKitDefaults,NULL),@"A command saved on leaving Settings updates the profile menu");
    [shell.window makeFirstResponder:nil];
    NSString *latexSaved=[TSIsolatedAppKitDefaults stringForKey:LatexCommandKey];
    Check(latexSaved.length>0,@"A LaTeX program is set");
    // An empty LaTeX program cannot be saved: nothing is stored, the field keeps what was typed, and the warning waits.
    EditOwnerField(owner,latex,@"");alerts=ownerAlertCount;resignKey();
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexCommandKey] isEqual:latexSaved] && ownerAlertCount==alerts,@"An invalid field is not saved and no warning is shown while Settings is not key");
    Check(latex.currentEditor!=nil && [latex.currentEditor.string isEqual:@""],@"An invalid field stays in editing as typed");
    becomeKey();
    Check(ownerAlertCount==alerts+1 && [[owner valueForKey:@"inputErrorPresented"]boolValue],@"The warning is shown when Settings is key again");
    // The warning sheet takes the key window from Settings: that leaves no second warning behind.
    resignKey();FinishOwnerAlert(NSAlertFirstButtonReturn);becomeKey();
    Check(ownerAlertCount==alerts+1 && latex.currentEditor!=nil && [latex.currentEditor.string isEqual:@""],@"The warning sheet leaves no second warning, and Continue Editing keeps the entry");
    becomeKey();
    Check(ownerAlertCount==alerts+1,@"The warning is shown once for one leaving");
    resignKey();becomeKey();Check(ownerAlertCount==alerts+2,@"Leaving again with the entry still invalid warns again on coming back");
    FinishOwnerAlert(NSAlertSecondButtonReturn);
    Check([latex.stringValue isEqual:latexSaved] && [[TSIsolatedAppKitDefaults stringForKey:LatexCommandKey] isEqual:latexSaved],@"Restore This Field shows the saved command");
    [shell.window makeFirstResponder:nil];
    // The profile menu follows a command as it is typed, before it is saved: one character changed shows Custom, and
    // typing the profile's command again shows the profile. Saving stays with Return, leaving the field or Settings.
    NSString *(^shownTitle)(void)=^NSString *{return profileChoice.titleOfSelectedItem ?: @"";};
    NSString *customTitle=NSLocalizedString(@"Custom",@"");
    // Typing on in the field being edited, without leaving it.
    void (^retype)(NSTextField *,NSString *)=^(NSTextField *field,NSString *text){
        Check(field.currentEditor!=nil,@"The field is still being typed in");
        field.currentEditor.string=text;[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    };
    [owner applyEngineProfileValues:TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,NO)];
    NSString *upCommand=TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,NO)[LatexGSCommandKey];
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:upCommand],@"The upLaTeX profile is applied before typing");
    EditOwnerField(owner,latexGS,[upCommand stringByAppendingString:@"x"]);
    Check(profileChoice.selectedTag==TSEngineProfileNone && [shownTitle() isEqual:customTitle] && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:upCommand] && latexGS.currentEditor!=nil,
          [NSString stringWithFormat:@"One character typed into a profile's command shows Custom at once, before it is saved: %@",shownTitle()]);
    retype(latexGS,[NSString stringWithFormat:@"  %@ ",upCommand]);
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:upCommand],
          [NSString stringWithFormat:@"Typing the profile's command again shows the profile again, as the match counts it: %@",shownTitle()]);
    EditOwnerField(owner,script,@"script-typed");
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"A field that sets no profile's value leaves the menu");
    [shell.window makeFirstResponder:nil];
    // Saved changed, the menu stays Custom; typing the profile's command shows the profile before it is saved.
    [shell.window makeFirstResponder:nil];
    EditOwnerField(owner,latexGS,@"my-uplatex");[shell.window makeFirstResponder:nil];
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:@"my-uplatex"] && profileChoice.selectedTag==TSEngineProfileNone,@"A changed command saved shows Custom");
    EditOwnerField(owner,latexGS,upCommand);
    Check(profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:@"my-uplatex"],
          [NSString stringWithFormat:@"Typing the profile's command over a saved change shows the profile before it is saved: %@",shownTitle()]);
    // Closing Settings saves what the menu shows.
    Check([owner windowShouldClose:shell.window] && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:upCommand] && profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"Closing Settings saves the command the menu followed");
    EditOwnerField(owner,latexGS,@"closing-uplatex");
    Check(profileChoice.selectedTag==TSEngineProfileNone && [owner windowShouldClose:shell.window] && [[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:@"closing-uplatex"] && profileChoice.selectedTag==TSEngineProfileNone,@"Closing Settings while the menu shows Custom saves the command typed");
    [owner applyEngineProfileValues:TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,NO)];
    // A command that cannot be saved shows Custom; leaving Settings does not save it, and Restore This Field shows the
    // profile again.
    EditOwnerField(owner,latexGS,@" ");alerts=ownerAlertCount;
    Check(profileChoice.selectedTag==TSEngineProfileNone,@"An empty command shows Custom while it is typed");
    resignKey();
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:upCommand] && profileChoice.selectedTag==TSEngineProfileNone && ownerAlertCount==alerts,@"Leaving Settings with an empty command saves nothing and keeps Custom for the text typed");
    becomeKey();
    Check(ownerAlertCount==alerts+1,@"Coming back warns about the empty command");
    FinishOwnerAlert(NSAlertSecondButtonReturn);
    Check([latexGS.stringValue isEqual:upCommand] && profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,[NSString stringWithFormat:@"Restore This Field shows the profile again: %@",shownTitle()]);
    [shell.window makeFirstResponder:nil];
    // kpsewhich: an empty field stands for its default, and the menu counts it so.
    NSTextField *kpsetool=[owner valueForKey:@"kpsetoolField"];
    [owner applyEngineProfileValues:TSEngineProfileValues(TSEngineProfilePdfLaTeX,NO)];
    NSString *pdfKpsetool=TSEngineProfileValues(TSEngineProfilePdfLaTeX,NO)[KpsetoolKey];
    Check([TSIsolatedAppKitDefaults.fallbacks[KpsetoolKey] isEqual:pdfKpsetool] && profileChoice.selectedTag==TSEngineProfilePdfLaTeX,@"The pdfLaTeX profile uses the default kpsewhich command");
    EditOwnerField(owner,kpsetool,@"kpsewhich -progname=xelatex");
    Check(profileChoice.selectedTag==TSEngineProfileNone,@"Another kpsewhich command typed shows Custom");
    retype(kpsetool,@"");
    Check(profileChoice.selectedTag==TSEngineProfilePdfLaTeX,[NSString stringWithFormat:@"An empty kpsewhich field counts as its default while it is typed: %@",shownTitle()]);
    [shell.window makeFirstResponder:nil];
    // Settings left by a profile applied with a value turned off stay Custom while a command is typed and typed back.
    [owner applyEngineProfileValues:TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,NO)];
    NSMutableDictionary *leftSettings=[NSMutableDictionary dictionary];
    for(TSPreferenceKey key in TSEngineProfileKeys()) leftSettings[key]=[TSIsolatedAppKitDefaults objectForKey:key];
    [owner setValue:leftSettings forKey:@"engineProfileLeftSettings"];
    [owner refreshEngineProfileFromDefaults:TSIsolatedAppKitDefaults];
    Check(profileChoice.selectedTag==TSEngineProfileNone,@"Settings left by a profile with a value turned off show Custom");
    EditOwnerField(owner,latexGS,@"left-uplatex");retype(latexGS,upCommand);
    Check(profileChoice.selectedTag==TSEngineProfileNone,@"Typing a command and typing it back keeps Custom for settings left by a profile");
    [shell.window makeFirstResponder:nil];
    Check(profileChoice.selectedTag==TSEngineProfileNone && [owner valueForKey:@"engineProfileLeftSettings"]!=nil,@"Saving the same command keeps the settings left by a profile");
    [owner setValue:nil forKey:@"engineProfileLeftSettings"];
    // Undo and Redo in the field change its text without a text-change notification: the menu follows them too, and
    // the text undone is what is saved.
    [owner applyEngineProfileValues:TSEngineProfileValues(TSEngineProfileUpLaTeXDvipdfmx,NO)];
    [latexGS selectText:nil];
    NSTextView *undoEditor=(NSTextView *)latexGS.currentEditor;
    Check([undoEditor isKindOfClass:NSTextView.class] && undoEditor.allowsUndo && undoEditor.undoManager!=nil,@"The field editor of a command undoes");
    [undoEditor insertText:@"x" replacementRange:NSMakeRange(undoEditor.string.length,0)];
    Check([undoEditor.string isEqual:[upCommand stringByAppendingString:@"x"]] && profileChoice.selectedTag==TSEngineProfileNone,@"Typing a character into the field editor shows Custom");
    [undoEditor tryToPerform:@selector(undo:) with:nil];
    Check([undoEditor.string isEqual:upCommand] && profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,[NSString stringWithFormat:@"Undo in the field shows the profile again: %@",shownTitle()]);
    [undoEditor tryToPerform:@selector(redo:) with:nil];
    Check([undoEditor.string isEqual:[upCommand stringByAppendingString:@"x"]] && profileChoice.selectedTag==TSEngineProfileNone,[NSString stringWithFormat:@"Redo in the field shows Custom again: %@",shownTitle()]);
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:upCommand],@"Undo and Redo save nothing");
    // Saved on leaving Settings, then undone in the field still being edited: leaving again saves the text undone.
    resignKey();becomeKey();
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:[upCommand stringByAppendingString:@"x"]] && latexGS.currentEditor==undoEditor && profileChoice.selectedTag==TSEngineProfileNone,@"Leaving Settings saves the text redone");
    [undoEditor tryToPerform:@selector(undo:) with:nil];
    Check([undoEditor.string isEqual:upCommand] && profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,[NSString stringWithFormat:@"Undo after a save shows the profile of the text undone: %@",shownTitle()]);
    resignKey();
    Check([[TSIsolatedAppKitDefaults stringForKey:LatexGSCommandKey] isEqual:upCommand] && profileChoice.selectedTag==TSEngineProfileUpLaTeXDvipdfmx,@"Undo after a save is saved on leaving again");
    [shell.window makeFirstResponder:nil];
    TSIsolatedAppKitDefaults.values = [saved mutableCopy];
    [owner updateControlsFromUserDefaults:TSIsolatedAppKitDefaults];
    [shell beginSession];
    method_setImplementation(alertMethod, originalAlert);
    method_setImplementation(sheetMethod, originalSheet);
    puts("PASS: owner field-editor navigation, restore, validation and close");
}
