// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#include "TSLegacyMenuKeyEquivalents.inc"
static NSDictionary *fixtureEntries;
static NSDictionary *FixtureEntries(NSString *path){NSCAssert([path hasSuffix:@"KeyEquivalents.plist"],@"Legacy filename");return fixtureEntries;}
static NSString *MenuShortcutsPath=@"/memory-only/Keyboard";
@interface LegacyEntry:NSObject
- (void)finishMenuKeyEquivalentsConfigure;
@end
@implementation LegacyEntry
// APPLICATION_ENTRY
@end
static void Apply(NSMenu *main,NSDictionary *entries){NSApp.mainMenu=main;fixtureEntries=entries;[[LegacyEntry new] finishMenuKeyEquivalentsConfigure];}
static void Check(BOOL ok, NSString *message) { if (!ok) {fprintf(stderr,"FAIL: %s\n",message.UTF8String);exit(1);} }
static NSMenuItem *Item(NSMenu *menu, NSString *title) {NSMenuItem *item=[[NSMenuItem alloc]initWithTitle:title action:NULL keyEquivalent:@""];[menu addItem:item];return item;}
int main(int argc,char **argv){@autoreleasepool{
 TSInstallAppKitIsolation();[NSApplication sharedApplication];
 NSDictionary *fixture=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:nil];
 for(NSString *title in [fixture[@"titles"] allValues])for(NSNumber *old in @[@YES,@NO]){
  NSMenu *main=[NSMenu new];NSMenuItem *source=Item(main,@"Source");source.submenu=[NSMenu new];
  NSMenuItem *bindings=Item(source.submenu,@"Key Bindings");NSMenuItem *toggle=bindings;
  if(old.boolValue){bindings.submenu=[NSMenu new];toggle=Item(bindings.submenu,title);Item(bindings.submenu,@"Edit Key Bindings File…");}
  toggle.identifier=@"TSShortcut.changeAutoComplete:.0";
  NSMenuItem *completion=Item(source.submenu,@"Add to Command Completion List");completion.identifier=@"TSShortcut.registerForCommandCompletion:.0";
  NSMenuItem *other=Item(source.submenu,@"Other");
  NSArray *key=@[@"k",@YES,@NO];
  for(NSString *child in @[@"1",title]){
   toggle.keyEquivalent=@"";
   Apply(main,@{@"1":@{@"1":@{child:key}}});
   Check([toggle.keyEquivalent isEqual:@"k"],@"Numeric parent plus legacy child retains toggle");
   toggle.keyEquivalent=@"";
   Apply(main,@{@"Source":@{@"Key Bindings":@{child:key}}});
   Check([toggle.keyEquivalent isEqual:@"k"],@"Named path retains toggle");
   for(NSNumber *option in @[@NO,@YES])for(NSNumber *control in @[@NO,@YES]){
    Apply(main,@{@"Source":@{@"Key Bindings":@{child:@[@"k",option,control]}}});
    NSEventModifierFlags mask=toggle.keyEquivalentModifierMask;
    Check((mask & NSEventModifierFlagCommand)!=0 && ((mask & NSEventModifierFlagOption)!=0)==option.boolValue && ((mask & NSEventModifierFlagControl)!=0)==control.boolValue,@"Legacy Command/Option/Control modifiers are retained independently");
   }
  }
  Apply(main,@{@"1":@{@"2":@{@"3":@[@"e",@NO,@NO]},@"3":@[@"z",@NO,@YES]},@"999":@{},@"-2":@{}});
  Check([other.keyEquivalent isEqual:@"z"] && (other.keyEquivalentModifierMask & NSEventModifierFlagControl) && [completion.keyEquivalent isEqual:@""],@"Removed completion or invalid menu does not interrupt other assignments");
  if(!old.boolValue){Check([toggle.keyEquivalent isEqual:@"k"],@"Removed editor never targets toggle");Apply(main,@{@"1":@{@"1":@{@"2":@[@"e",@NO,@NO],@"Edit Key Bindings File…":@[@"e",@NO,@NO]}}});Check([toggle.keyEquivalent isEqual:@"k"],@"Removed editor compatibility entries stay inert");}
  Apply(main,@{@"1":@{@"3":@[],@"999":@[@"x",@NO,@NO],@"-1":@[@"x",@NO,@NO],@"2":@{@"999":@[@"x",@NO,@NO],@"1":@[@"a",@NO,@NO],@"2":@[@"b",@NO,@NO]}}});
  Check([other.keyEquivalent isEqual:@"z"],@"Malformed entries do not rewrite unrelated keys");
  Check([completion.keyEquivalent isEqual:@"a"] && [other.keyEquivalent isEqual:@"z"],@"Every child dictionary entry is processed; the former Marks position stays inert");
 }
 // Source › Show Status Bar is new in 6.00, right after Show Line Numbers: positions saved before skip it.
 {
  TSLegacyMenuHadFindAndReplace=1;
  NSMenu *main=[NSMenu new];NSMenuItem *source=Item(main,@"Source");source.submenu=[NSMenu new];
  NSMenuItem *numbers=Item(source.submenu,@"Show Line Numbers");numbers.identifier=@"TSShortcut.showHideLineNumbers:.0";
  NSMenuItem *bar=Item(source.submenu,@"Show Status Bar");bar.identifier=@"TSShortcut.toggleStatusBar:.0";
  NSMenuItem *syntax=Item(source.submenu,@"Syntax Highlighting");syntax.identifier=@"TSShortcut.toggleSyntaxColor:.14";
  Apply(main,@{@"1":@{@"1":@[@"1",@NO,@YES],@"2":@[@"2",@NO,@YES]}});
  Check([numbers.keyEquivalent isEqual:@"1"] && [syntax.keyEquivalent isEqual:@"2"] && [bar.keyEquivalent isEqual:@""],@"positions skip Show Status Bar, added in 6.00");
  Apply(main,@{@"Source":@{@"Show Status Bar":@[@"b",@NO,@YES]}});
  Check([bar.keyEquivalent isEqual:@"b"],@"the title reaches Show Status Bar");
  // Saved under the titles before 6.00: Show Syntax Color, and Syntax Color expl3 Code in German.
  NSMenuItem *expl=Item(source.submenu,@"Highlight expl3 Code");expl.identifier=@"TSShortcut.toggleExplColor:.0";
  Apply(main,@{@"Source":@{@"Show Syntax Color":@[@"y",@NO,@YES],@"expl3-Syntax farblich hervorheben":@[@"x",@NO,@YES]}});
  Check([syntax.keyEquivalent isEqual:@"y"] && [expl.keyEquivalent isEqual:@"x"],@"the former titles reach Syntax Highlighting and Highlight expl3 Code");
  // Source › Highlight Index Entries is new in 6.00, right after Highlight expl3 Code: positions saved before skip it,
  // so the position of Highlight Current Line still reaches it; the title reaches the new item.
  NSMenuItem *index=Item(source.submenu,@"Highlight Index Entries");index.identifier=@"TSShortcut.toggleIndexColor:.0";
  NSMenuItem *line=Item(source.submenu,@"Highlight Current Line");line.identifier=@"TSShortcut.toggleSyntaxColorEntry:.14";
  Apply(main,@{@"1":@{@"3":@[@"3",@NO,@YES],@"4":@[@"4",@NO,@YES]}});
  Check([expl.keyEquivalent isEqual:@"3"] && [line.keyEquivalent isEqual:@"4"] && [index.keyEquivalent isEqual:@""],@"positions skip Highlight Index Entries, added in 6.00");
  Apply(main,@{@"Source":@{@"Highlight Index Entries":@[@"i",@NO,@YES]}});
  Check([index.keyEquivalent isEqual:@"i"],@"the title reaches Highlight Index Entries");
 }
 // Titles corrected in 6.00 still reach their items: Key Bindings under its former names (with the Toggle On/Off
 // child of 5.58 and on its own), and the misspelled, untranslated or misspaced titles of four other items.
 {
  NSArray *bindings=@[@"Autovervollständigung",@"Autocompleción",@"Raccourcis clavier",@"Autocompletamento",@"Auto Completion",@"Auto Completar",@"Completare automată",@"自动更正"];
  for(NSString *former in bindings){
   NSMenu *main=[NSMenu new];NSMenuItem *source=Item(main,@"Source");source.submenu=[NSMenu new];
   NSMenuItem *toggle=Item(source.submenu,@"Tastenbelegungen");toggle.identifier=@"TSShortcut.changeAutoComplete:.0";
   NSMenuItem *other=Item(source.submenu,@"Other");
   Apply(main,@{@"Source":@{former:@{@"Ein/Aus":@[@"k",@NO,@YES]}}});
   Check([toggle.keyEquivalent isEqual:@"k"] && [other.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"the former title %@ with Toggle On/Off reaches Key Bindings",former]);
   toggle.keyEquivalent=@"";
   Apply(main,@{@"Source":@{former:@[@"j",@NO,@YES]}});
   Check([toggle.keyEquivalent isEqual:@"j"],[NSString stringWithFormat:@"the former title %@ reaches Key Bindings",former]);
  }
  NSArray *others=@[@[@"TIFF (unkmprimiert)",@"TIFF (unkomprimiert)",@"TSShortcut.changeImageCopyType:.1"],
                    @[@"Setzen mit Alternate Engine",@"Setzen mit alternativer Engine",@"TSShortcut.doAlternateTypeset:.-2"],
                    @[@"Panel matrices...",@"Panel de matrices...",@"TSShortcut.displayMatrixPanel:.0"],
                    @[@"~/라이브러리/TeXshop 폴더열기",@"~/라이브러리/TeXShop 폴더 열기",@"TSShortcut.GotoLibraryTeXShop:.0"]];
  for(NSArray *entry in others){
   NSMenu *main=[NSMenu new];NSMenuItem *menu=Item(main,@"Menu");menu.submenu=[NSMenu new];
   Item(menu.submenu,@"Before");
   NSMenuItem *item=Item(menu.submenu,entry[1]);item.identifier=entry[2];
   Apply(main,@{@"Menu":@{entry[0]:@[@"u",@NO,@YES]}});
   Check([item.keyEquivalent isEqual:@"u"],[NSString stringWithFormat:@"the former title %@ reaches %@",entry[0],entry[1]]);
  }
  printf("PASS: %lu former Key Bindings titles and %lu other titles corrected in 6.00 reach their items\n",(unsigned long)bindings.count,(unsigned long)others.count);
 }
 // Help › TeX Live Documentation in Japanese was written without the space before 6.00.
 {
  NSMenu *main=[NSMenu new];NSMenuItem *help=Item(main,@"ヘルプ");help.submenu=[NSMenu new];
  NSMenuItem *doc=Item(help.submenu,@"TeX Liveドキュメント（英語）");doc.identifier=@"TSShortcut.displayTeXLiveDocumentation:.0";
  Apply(main,@{@"ヘルプ":@{@"TeXLiveドキュメント（英語）":@[@"t",@NO,@YES]}});
  Check([doc.keyEquivalent isEqual:@"t"],@"the former Japanese title reaches TeX Live Documentation");
 }
 // Help: 6.00 moved the older documents into the Older Documents submenu, removed Short Course Supplements --> Desktop,
 // marks the English-only documents in every language and corrected some titles; 6.00 beta also added Spell Checking Help at launch.
 // Positions and titles saved before still reach the same items.
 {
  NSMenu *main=[NSMenu new];NSMenuItem *helpTop=Item(main,@"Help");helpTop.submenu=[NSMenu new];NSMenu *help=helpTop.submenu;
  NSMutableDictionary<NSString *,NSMenuItem *> *by=[NSMutableDictionary dictionary];
  NSMenuItem *(^add)(NSMenu *,NSString *,NSString *)=^NSMenuItem *(NSMenu *menu,NSString *title,NSString *action){
   NSMenuItem *item=Item(menu,title);item.identifier=[NSString stringWithFormat:@"TSShortcut.%@:.0",action];by[action]=item;return item;};
  add(help,@"Acerca de esta versión (en inglés)",@"displayThisRelease");add(help,@"Cambios (en inglés)",@"displayChanges");[help addItem:NSMenuItem.separatorItem];
  add(help,@"Documentación de TeX Live",@"displayTeXLiveDocumentation");add(help,@"Mostrar ayuda del paquete...",@"displayHelpForPackage");[help addItem:NSMenuItem.separatorItem];
  add(help,@"Primeros pasos con TeXShop (en inglés)",@"displayGettingStartedTeXShop");NSMenuItem *spell=Item(help,@"Ayuda de la revisión ortográfica");
  add(help,@"Manual de TeXShop (en inglés)",@"displayManual");[help addItem:NSMenuItem.separatorItem];
  add(help,@"Comandos HTML (en inglés)",@"displayHTMLHelp");add(help,@"Panel de ayuda de TeXShop...",@"showHelp");
  add(help,@"Codificaciones de archivos y TeXShop (en inglés)",@"displayFileEncoding");add(help,@"Líneas mágicas y ajustes ocultos (en inglés)",@"displayCommentLines");
  [help addItem:NSMenuItem.separatorItem];NSMenuItem *olderTop=Item(help,@"Documentos anteriores");olderTop.submenu=[NSMenu new];NSMenu *older=olderTop.submenu;
  add(older,@"Consejos y trucos en TeXShop (en inglés)",@"displayTipsandTricks");add(older,@"Confusiones entre utilidades de TeXShop (en inglés)",@"displayTeXShopConfusion");
  add(older,@"Tipografías recientes para TeX (en inglés)",@"displayRecentTeXFonts");add(older,@"Notas sobre AppleScript en TeXShop (en inglés)",@"displayNotesonApplescript");
  [older addItem:NSMenuItem.separatorItem];add(older,@"Primeros pasos con tipografía general (en inglés)",@"displayGettingStartedXeTeX");
  add(older,@"Primeros pasos con tipografía matemática (en inglés)",@"displayGettingStartedLatex");[older addItem:NSMenuItem.separatorItem];
  add(older,@"Curso corto de George Grätzer (en inglés)",@"displayShortCourse");add(older,@"Tablas de símbolos del curso (en inglés)",@"displayTables");
  NSMenuItem *style=Item(main,@"Open Style File...");style.identifier=@"TSShortcut.displayStyleFile:.0";
  void (^reset)(void)=^{for(NSMenuItem *item in by.allValues)item.keyEquivalent=@"";spell.keyEquivalent=@"";style.keyEquivalent=@"";};
  // Former positions, as in the Help menu of 5.59 and before (KeyEquivalents.plist gave way to Settings › Keyboard in 5.60): 6 was
  // Open Style File, 8 First Steps, 9 a separator, 10 the Manual, 15 Tips and Tricks, 17 Comment Lines, 24 the Short Course, 25 the
  // removed Supplements, 26 Symbol Tables.
  NSDictionary *positions=@{@"8":@"displayGettingStartedTeXShop",@"10":@"displayManual",@"15":@"displayTipsandTricks",@"17":@"displayCommentLines",
                            @"19":@"displayNotesonApplescript",@"21":@"displayGettingStartedXeTeX",@"23":@"displayGettingStartedLatex",@"24":@"displayShortCourse",@"26":@"displayTables"};
  for(NSString *helpKey in @[@"1",@"Help"]){
   for(NSString *position in positions){
    reset();Apply(main,@{helpKey:@{position:@[@"j",@NO,@YES]}});
    Check([by[positions[position]].keyEquivalent isEqual:@"j"] && [spell.keyEquivalent isEqual:@""],
          [NSString stringWithFormat:@"former Help position %@ reaches %@, not Spell Checking Help",position,positions[position]]);
   }
   reset();Apply(main,@{helpKey:@{@"6":@[@"s",@NO,@YES],@"25":@[@"x",@NO,@YES]}});
   BOOL quiet=[style.keyEquivalent isEqual:@"s"];
   for(NSMenuItem *item in by.allValues)if(item.keyEquivalent.length)quiet=NO;
   Check(quiet,@"former position 6 reaches Open Style File; the place of the removed Supplements reaches no item");
  }
  // Titles saved before 6.00: without the mark, with the stray line end, and corrected ones.
  reset();Apply(main,@{@"Help":@{@"Cambios":@[@"c",@NO,@YES],@"Líneas mágicas y ajustes ocultos\n":@[@"l",@NO,@YES],@"Consejos y trucos en TeXShop":@[@"t",@NO,@YES],
                                 @"Introductie symbooltabellen":@[@"y",@NO,@YES],@"Exibir ajuda para o pacote":@[@"p",@NO,@YES],@"TeXShopヘルプパネル":@[@"h",@NO,@YES]}});
  Check([by[@"displayChanges"].keyEquivalent isEqual:@"c"] && [by[@"displayCommentLines"].keyEquivalent isEqual:@"l"] && [by[@"displayTipsandTricks"].keyEquivalent isEqual:@"t"] &&
        [by[@"displayTables"].keyEquivalent isEqual:@"y"] && [by[@"displayHelpForPackage"].keyEquivalent isEqual:@"p"] && [by[@"showHelp"].keyEquivalent isEqual:@"h"],
        @"titles saved before 6.00 reach the Help items, also inside Older Documents");
 }
 // Edit › Find: only the English menu had Find and Replace… before 6.00. Positions saved for another language's menu
 // skip it, which that menu now has after Find…; the English positions count it, as before. Titles reach it in both.
 for(NSNumber *english in @[@YES,@NO]){
  NSMenu *main=[NSMenu new];NSMenuItem *edit=Item(main,@"Edit");edit.submenu=[NSMenu new];
  NSMenuItem *findItem=Item(edit.submenu,@"Find");findItem.submenu=[NSMenu new];
  NSMenuItem *find=Item(findItem.submenu,@"Find…");NSMenuItem *replace=Item(findItem.submenu,@"Find and Replace…");replace.identifier=@"TSShortcut.performTextFinderAction:.12";
  NSMenuItem *next=Item(findItem.submenu,@"Find Next");NSMenuItem *previous=Item(findItem.submenu,@"Find Previous");
  TSLegacyMenuHadFindAndReplace=english.intValue;
  Apply(main,@{@"Edit":@{@"Find":@{@"2":@[@"n",@NO,@YES],@"3":@[@"p",@NO,@YES],@"1":@[@"f",@NO,@YES]}}});
  NSString *language=english.boolValue?@"English":@"another language";
  Check([find.keyEquivalent isEqual:@"f"],[NSString stringWithFormat:@"%@: position 1 is Find…",language]);
  if(english.boolValue) Check([replace.keyEquivalent isEqual:@"n"] && [next.keyEquivalent isEqual:@"p"] && [previous.keyEquivalent isEqual:@""],@"English: positions count Find and Replace…, as in 5.58");
  else Check([next.keyEquivalent isEqual:@"n"] && [previous.keyEquivalent isEqual:@"p"] && [replace.keyEquivalent isEqual:@""],@"another language: positions skip the Find and Replace… added in 6.00");
  replace.keyEquivalent=@"";
  Apply(main,@{@"2":@{@"1":@{@"Find and Replace…":@[@"r",@NO,@YES]}}});
  Check([replace.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"%@: a missing top-level position changes nothing",language]);
  Apply(main,@{@"Edit":@{@"Find":@{@"Find and Replace…":@[@"r",@NO,@YES]}}});
  Check([replace.keyEquivalent isEqual:@"r"],[NSString stringWithFormat:@"%@: the title reaches Find and Replace…",language]);
 }
 TSLegacyMenuHadFindAndReplace=1;
 Check(TSLegacyMenuPathHadFindAndReplace(@"/Applications/TeXShop.app/Contents/Resources/Base.lproj/MainMenu.nib") && TSLegacyMenuPathHadFindAndReplace(nil)
       && !TSLegacyMenuPathHadFindAndReplace(@"/Applications/TeXShop.app/Contents/Resources/ja.lproj/MainMenu.nib")
       && !TSLegacyMenuPathHadFindAndReplace(@"/Applications/TeXShop.app/Contents/Resources/pt-PT.lproj/MainMenu.nib"),
       @"the Base menu had Find and Replace… before 6.00, the other languages' menus did not");
 // Source › Command Completion was a submenu whose first item was Add Word. It is now
 // the command itself, Add to Command Completion List, at the same position.
 NSDictionary *completions=fixture[@"command_completion"];
 Check(completions.count==12,@"Former Command Completion titles for 12 languages");
 for(NSString *language in completions){
  NSString *former=completions[language][0];NSArray *words=completions[language][1];
  NSMenu *main=[NSMenu new];NSMenuItem *source=Item(main,@"Source");source.submenu=[NSMenu new];
  NSMenuItem *bindings=Item(source.submenu,@"Key Bindings");bindings.identifier=@"TSShortcut.changeAutoComplete:.0";
  NSMenuItem *completion=Item(source.submenu,@"Add to Command Completion List");completion.identifier=@"TSShortcut.registerForCommandCompletion:.0";
  NSMenuItem *wrap=Item(source.submenu,@"Wrap Lines");wrap.submenu=[NSMenu new];NSMenuItem *none=Item(wrap.submenu,@"None");
  void (^reset)(void)=^{for(NSMenuItem *item in @[bindings,completion,none])item.keyEquivalent=@"";};
  for(NSString *parent in @[former,@"2"])for(NSString *child in [words arrayByAddingObject:@"1"]){
   reset();Apply(main,@{@"Source":@{parent:@{child:@[@"w",@YES,@YES]}}});
   NSEventModifierFlags mask=completion.keyEquivalentModifierMask;
   Check([completion.keyEquivalent isEqual:@"w"] && (mask & NSEventModifierFlagOption) && (mask & NSEventModifierFlagControl) && [bindings.keyEquivalent isEqual:@""] && [none.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"%@: Source › %@ › %@ reaches Add to Command Completion List",language,parent,child]);
  }
  reset();Apply(main,@{@"1":@{former:@{@"2":@{@"1":@[@"m",@NO,@NO]},@"3":@[@"e",@NO,@NO],@"Marks":@[@"m",@NO,@NO],@"Edit Command Completion File...":@[@"e",@NO,@NO]}}});
  Check([completion.keyEquivalent isEqual:@""] && [bindings.keyEquivalent isEqual:@""] && [none.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"%@: the other former Command Completion items stay inert",language]);
  reset();Apply(main,@{@"Source":@{@"Add to Command Completion List":@[@"j",@NO,@YES],@"Wrap Lines":@{@"1":@[@"n",@NO,@NO]}}});
  Check([completion.keyEquivalent isEqual:@"j"] && [none.keyEquivalent isEqual:@"n"],@"The current title and the submenu after it still apply");
  reset();Apply(main,@{@"Source":@{@"Wrap Lines":@{former:@[@"x",@NO,@NO]}}});
  Check([completion.keyEquivalent isEqual:@""] && [none.keyEquivalent isEqual:@""],@"A former title only names the item in the Source menu");
 }
 // Japanese and Chinese titles lost the space between CJK and Latin text in 5.60.
 {
  NSMenu *main=[NSMenu new];NSMenuItem *appTop=Item(main,@"TeXShop");appTop.submenu=[NSMenu new];
  NSMenuItem *hide=Item(appTop.submenu,@"TeXShopを隠す");NSMenuItem *engine=Item(appTop.submenu,@"TeX引擎");
  NSMenuItem *korean=Item(appTop.submenu,@"Safari종료");NSMenuItem *exact=Item(appTop.submenu,@"LaTeX パネル");NSMenuItem *joined=Item(appTop.submenu,@"LaTeXパネル");
  Apply(main,@{@"TeXShop":@{@"TeXShop を隠す":@[@"h",@NO,@NO],@"TeX 引擎":@[@"e",@NO,@NO],@"Safari 종료":@[@"q",@NO,@NO],@"LaTeX パネル":@[@"l",@NO,@NO]}});
  Check([hide.keyEquivalent isEqual:@"h"] && [engine.keyEquivalent isEqual:@"e"],@"Titles saved with a space between CJK and Latin text reach the current titles");
  Check([korean.keyEquivalent isEqual:@""],@"Korean word spacing is not ignored");
  Check([exact.keyEquivalent isEqual:@"l"] && [joined.keyEquivalent isEqual:@""],@"An exact title match wins over a spacing match");
 }
 // Open Style File moved from Help (after Show Help for Package) to File (after Open).
 // Legacy entries name or number the items as they were before the move.
 for(NSNumber *numericMenus in @[@NO,@YES]){
  NSMenu *main=[NSMenu new];
  NSMenuItem *fileTop=Item(main,@"File");fileTop.submenu=[NSMenu new];NSMenu *file=fileTop.submenu;
  Item(file,@"New");Item(file,@"New from Stationery...");NSMenuItem *open=Item(file,@"Open...");open.identifier=@"TSShortcut.openDocument:.0";
  NSMenuItem *style=Item(file,@"Open Style File...");style.identifier=@"TSShortcut.displayStyleFile:.0";
  Item(file,@"Open Recent");Item(file,@"Open for Preview...");[file addItem:NSMenuItem.separatorItem];
  NSMenuItem *close=Item(file,@"Close");NSMenuItem *save=Item(file,@"Save");
  NSMenuItem *helpTop=Item(main,@"Help");helpTop.submenu=[NSMenu new];NSMenu *help=helpTop.submenu;
  Item(help,@"TeXShop Help");[help addItem:NSMenuItem.separatorItem];Item(help,@"TeX Live Documentation");
  NSMenuItem *package=Item(help,@"Show Help for Package...");package.identifier=@"TSShortcut.displayHelpForPackage:.0";
  NSMenuItem *helpSeparator=NSMenuItem.separatorItem;[help addItem:helpSeparator];NSMenuItem *first=Item(help,@"First Steps with TeXShop");
  NSString *fileKey=numericMenus.boolValue?@"1":@"File",*helpKey=numericMenus.boolValue?@"2":@"Help";
  void (^reset)(void)=^{for(NSMenuItem *item in @[style,close,save,package,first,helpSeparator]){item.keyEquivalent=@"";}};
  reset();Apply(main,@{helpKey:@{@"Open Style File...":@[@"j",@NO,@NO]}});
  Check([style.keyEquivalent isEqual:@"j"],@"Former Help path by name reaches the moved Open Style File");
  reset();Apply(main,@{helpKey:@{@"5":@[@"j",@NO,@NO]}});
  Check([style.keyEquivalent isEqual:@"j"] && [first.keyEquivalent isEqual:@""] && [helpSeparator.keyEquivalent isEqual:@""],@"Former Help position of Open Style File reaches it, not the separator");
  reset();Apply(main,@{helpKey:@{@"7":@[@"k",@NO,@NO]}});
  Check([first.keyEquivalent isEqual:@"k"],@"Help items after the former position keep their former numbers");
  reset();Apply(main,@{fileKey:@{@"8":@[@"j",@NO,@NO],@"4":@[@"r",@NO,@NO]}});
  Check([save.keyEquivalent isEqual:@"j"] && [close.keyEquivalent isEqual:@""] && [style.keyEquivalent isEqual:@""],@"File positions after Open keep their former numbers instead of shifting to Close");
  reset();Apply(main,@{fileKey:@{@"Open Style File...":@[@"j",@NO,@NO],@"Save":@[@"s",@NO,@NO]}});
  Check([style.keyEquivalent isEqual:@"j"] && [save.keyEquivalent isEqual:@"s"],@"Names in the current File menu still apply");
 }
 // Abort Typesetting moved from File (right before Trash Aux Files) to Typeset (after Typeset and its alternates), 6.01.
 // Legacy entries name or number the items of both menus as they were before the move.
 for(NSNumber *numericMenus in @[@NO,@YES]){
  NSMenu *main=[NSMenu new];
  NSMenuItem *fileTop=Item(main,@"File");fileTop.submenu=[NSMenu new];NSMenu *file=fileTop.submenu;
  Item(file,@"New");NSMenuItem *tiff=Item(file,@"Convert TIFF");[file addItem:NSMenuItem.separatorItem];
  NSMenuItem *trash=Item(file,@"Trash Aux Files");trash.identifier=@"TSShortcut.trashAUXFiles:.0";
  NSMenuItem *typesetTop=Item(main,@"Typeset");typesetTop.submenu=[NSMenu new];NSMenu *typeset=typesetTop.submenu;
  NSMenuItem *run=Item(typeset,@"Typeset");NSMenuItem *alternate=Item(typeset,@"Typeset with Alternate Engine");
  NSMenuItem *abort=Item(typeset,@"Abort Typesetting");abort.identifier=@"TSShortcut.abort:.0";
  NSMenuItem *typesetSeparator=NSMenuItem.separatorItem;[typeset addItem:typesetSeparator];NSMenuItem *plain=Item(typeset,@"plain TeX");
  NSString *fileKey=numericMenus.boolValue?@"1":@"File",*typesetKey=numericMenus.boolValue?@"2":@"Typeset";
  void (^reset)(void)=^{for(NSMenuItem *item in @[tiff,trash,run,alternate,abort,typesetSeparator,plain]){item.keyEquivalent=@"";}};
  reset();Apply(main,@{fileKey:@{@"4":@[@"j",@YES,@YES]}});
  Check([abort.keyEquivalent isEqual:@"j"] && [trash.keyEquivalent isEqual:@""],@"Former File position of Abort Typesetting reaches it, not Trash Aux Files");
  reset();Apply(main,@{fileKey:@{@"5":@[@"k",@NO,@YES]}});
  Check([trash.keyEquivalent isEqual:@"k"] && [abort.keyEquivalent isEqual:@""],@"Trash Aux Files keeps its former File position");
  reset();Apply(main,@{typesetKey:@{@"2":@[@"m",@NO,@NO],@"4":@[@"p",@NO,@NO]}});
  Check([alternate.keyEquivalent isEqual:@"m"] && [plain.keyEquivalent isEqual:@"p"] && [abort.keyEquivalent isEqual:@""],@"Typeset positions skip Abort Typesetting, as before the move");
  for(NSString *title in @[@"Abort Typesetting",@"Interrompi Compilazione",@"Abandonează compilarea"]){
   reset();Apply(main,@{fileKey:@{title:@[@"j",@YES,@YES]}});
   Check([abort.keyEquivalent isEqual:@"j"] && [trash.keyEquivalent isEqual:@""],@"A former File path by name reaches the moved Abort Typesetting");
  }
  reset();Apply(main,@{typesetKey:@{@"Abort Typesetting":@[@"j",@YES,@YES]}});
  Check([abort.keyEquivalent isEqual:@"j"],@"The current Typeset path by name reaches Abort Typesetting");
 }
 // The typesetting methods in the Typeset menu were renamed Direct PDF and Via DVI.
 // Entries naming them by a former title in any language still reach them.
 NSDictionary *methods=fixture[@"typeset_methods"];
 Check(methods.count==12,@"Former typesetting method titles for 12 languages");
 for(NSString *language in methods){
  NSArray *former=methods[language];
  NSMenu *main=[NSMenu new];NSMenuItem *typesetTop=Item(main,@"Typeset");typesetTop.submenu=[NSMenu new];NSMenu *typeset=typesetTop.submenu;
  Item(typeset,@"Typeset");NSMenuItem *pdf=Item(typeset,@"Direct PDF");pdf.identifier=@"TSShortcut.doChooseMethod:.100";
  NSMenuItem *dvi=Item(typeset,@"Via DVI");dvi.identifier=@"TSShortcut.doChooseMethod:.101";
  NSMenuItem *personal=Item(typeset,@"Personal Script");personal.identifier=@"TSShortcut.doChooseMethod:.102";
  Apply(main,@{@"Typeset":@{former[0]:@[@"1",@NO,@YES],former[1]:@[@"2",@YES,@NO]}});
  Check([pdf.keyEquivalent isEqual:@"1"] && (pdf.keyEquivalentModifierMask & NSEventModifierFlagControl) && [dvi.keyEquivalent isEqual:@"2"] && (dvi.keyEquivalentModifierMask & NSEventModifierFlagOption) && [personal.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"Former %@ titles reach Direct PDF and Via DVI",language]);
  for(NSMenuItem *item in @[pdf,dvi,personal])item.keyEquivalent=@"";
  Apply(main,@{@"Typeset":@{@"Direct PDF":@[@"3",@NO,@NO],@"4":@[@"4",@NO,@NO]}});
  Check([pdf.keyEquivalent isEqual:@"3"] && [personal.keyEquivalent isEqual:@"4"] && [dvi.keyEquivalent isEqual:@""],@"Current titles and positions still apply");
 }
 {
  NSMenu *main=[NSMenu new];NSMenuItem *typesetTop=Item(main,@"Typeset");typesetTop.submenu=[NSMenu new];
  NSMenuItem *dvi=Item(typesetTop.submenu,@"DVI経由");dvi.identifier=@"TSShortcut.doChooseMethod:.101";
  Apply(main,@{@"Typeset":@{@"TeX和DVI":@[@"5",@NO,@NO]}});
  Check([dvi.keyEquivalent isEqual:@"5"],@"A former title reaches its item with or without the space between CJK and Latin text");
 }
 // Titles that had a stray space at the start or end lost it in 6.00. Entries saved with
 // the former title, in the menus as they are now in each language, still reach the item.
 NSArray *stray=fixture[@"stray_spaces"];
 Check(stray.count==18,@"18 former titles with a stray space");
 NSUInteger reached=0;
 for(NSDictionary *entry in stray){
  NSArray<NSString *> *former=entry[@"former"],*current=entry[@"current"];
  NSString *where=[NSString stringWithFormat:@"%@: %@",entry[@"language"],[former componentsJoinedByString:@" › "]];
  Check(former.count==current.count && ![former isEqual:current],where);
  for(NSUInteger i=0;i<former.count;i++)Check([TSLegacyComparableTitle(former[i]) isEqualToString:TSLegacyComparableTitle(current[i])],[where stringByAppendingString:@": former and current titles compare equal"]);
  if(former.count>3)continue; // KeyEquivalents.plist reaches three levels at most
  NSMenu *main=[NSMenu new];NSMenu *menu=main;NSMenuItem *leaf=nil;NSMutableArray<NSMenuItem *> *decoys=[NSMutableArray array];
  for(NSString *title in current){
   if(menu!=main)[decoys addObject:Item(menu,[title stringByAppendingString:@" 2"])];
   leaf=Item(menu,title);
   if(title!=current.lastObject){leaf.submenu=[NSMenu new];menu=leaf.submenu;}
  }
  NSArray *key=@[@"y",@YES,@NO];id entries=key;
  for(NSInteger i=(NSInteger)former.count-1;i>=1;i--)entries=@{former[i]:entries};
  Apply(main,@{former[0]:entries});
  Check([leaf.keyEquivalent isEqual:@"y"] && (leaf.keyEquivalentModifierMask & NSEventModifierFlagOption),[where stringByAppendingString:@": the former title reaches the item"]);
  for(NSMenuItem *decoy in decoys)Check([decoy.keyEquivalent isEqual:@""],[where stringByAppendingString:@": no other item is reached"]);
  reached++;
 }
 Check(reached==17,@"17 of the former titles are within the three levels KeyEquivalents.plist reaches");
 {
  NSMenu *main=[NSMenu new];NSMenuItem *top=Item(main,@"Window");top.submenu=[NSMenu new];
  NSMenuItem *spaced=Item(top.submenu,@" Switch Views");NSMenuItem *plain=Item(top.submenu,@"Switch Views");
  NSMenuItem *korean=Item(top.submenu,@"보기 전환");[top.submenu addItem:NSMenuItem.separatorItem];NSMenuItem *separator=top.submenu.itemArray.lastObject;
  Apply(main,@{@"Window":@{@" Switch Views":@[@"1",@NO,@NO],@"보기전환":@[@"2",@NO,@NO],@" ":@[@"3",@NO,@NO]}});
  Check([spaced.keyEquivalent isEqual:@"1"] && [plain.keyEquivalent isEqual:@""],@"An exact title match wins over a match without the stray space");
  Check([korean.keyEquivalent isEqual:@""],@"A space inside a Korean title still matters");
  Check([separator.keyEquivalent isEqual:@""],@"A title of spaces alone names no item");
  Apply(main,@{@"Window":@{@" 보기  전환":@[@"4",@NO,@NO]}});
  Check([korean.keyEquivalent isEqual:@"4"],@"A doubled space inside a former title compares as one");
 }
 // Command completion and the mark keys own Tab and Escape: as in recording, a saved key never takes them,
 // another control character or Delete. The item keeps its key; other saved keys still apply.
 {
  NSMenu *main=[NSMenu new];NSMenuItem *file=Item(main,@"File");file.submenu=[NSMenu new];
  NSMenuItem *open=Item(file.submenu,@"Open…");open.keyEquivalent=@"o";
  for(NSString *k in @[@"\t",@"\x19",@"\x1b",@"\x7f",@"\x03"])for(NSNumber *option in @[@NO,@YES])for(NSNumber *control in @[@NO,@YES]){
   Apply(main,@{@"File":@{@"Open…":@[k,option,control]}});
   Check([open.keyEquivalent isEqual:@"o"] && open.keyEquivalentModifierMask==NSEventModifierFlagCommand,@"a saved Tab, Escape, control character or Delete is not applied");
  }
  Apply(main,@{@"File":@{@"Open…":@[@"p",@NO,@YES]}});
  Check([open.keyEquivalent isEqual:@"p"] && (open.keyEquivalentModifierMask & NSEventModifierFlagControl),@"an ordinary saved key still applies");
  NSString *f5=[NSString stringWithFormat:@"%C",(unichar)NSF5FunctionKey];
  Apply(main,@{@"File":@{@"Open…":@[f5,@NO,@NO]}});Check([open.keyEquivalent isEqual:f5],@"a saved function key still applies");
  Apply(main,@{@"File":@{@"Open…":@[@"",@NO,@NO]}});Check(open.keyEquivalent.length==0,@"a saved empty key still removes the shortcut");
  puts("PASS: saved Tab, Escape, control characters and Delete are not applied; ordinary keys, function keys and removal still are");
 }
 // Positions in the Edit menu were saved for the menu of 5.58: the items 6.00 added there (Copy with Style, Swap with
 // Clipboard, Character Type Conversion, Unicode Normalization, Marks) are skipped, in every language, so that each
 // position still reaches the command it named. argv[2] holds, per language, the compiled menu of now and the actions
 // of the 5.58 Edit menu (the first action of a submenu), position by position.
 if(argc>2){
  NSDictionary *edits=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:nil];
  for(NSString *language in edits){
   NSNib *nib=[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:edits[language][@"nib"]] bundle:nil];NSArray *objects=nil;
   Check([nib instantiateWithOwner:NSApp topLevelObjects:&objects],language);
   NSMenu *main=nil;for(id o in objects)if([o isKindOfClass:NSMenu.class]&&[o numberOfItems]>5)main=o;
   NSMenu *edit=nil;for(NSMenuItem *top in main.itemArray)for(NSMenuItem *i in top.submenu.itemArray)if(i.action==@selector(undo:))edit=top.submenu;
   NSArray *old=edits[language][@"actions"];
   for(NSUInteger i=0;i<old.count;i++){
    if([old[i] length]==0)continue;
    NSMenuItem *item=TSLegacyMenuItem(edit,[NSString stringWithFormat:@"%lu",(unsigned long)i+1]);
    // A submenu counts by its items, which may have gained some (Change Encoding joined Transformations).
    NSString *action=NSStringFromSelector(item.action);
    for(NSMenuItem *child in item.submenu.itemArray)if([NSStringFromSelector(child.action) isEqual:old[i]])action=old[i];
    Check([action isEqual:old[i]],[NSString stringWithFormat:@"%@: Edit position %lu reaches %@, not %@",language,(unsigned long)i+1,action,old[i]]);
   }
  }
  printf("PASS: Edit menu positions of 5.58 reach the same commands in %lu languages\n",(unsigned long)edits.count);
  // Positions in the Preview menu saved before Rotate Page View Clockwise and Counterclockwise were added (6.00 RC5) still
  // reach the commands they named (#81).
  for(NSString *language in edits){
   NSNib *nib=[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:edits[language][@"nib"]] bundle:nil];NSArray *objects=nil;
   Check([nib instantiateWithOwner:NSApp topLevelObjects:&objects],language);
   NSMenu *main=nil;for(id o in objects)if([o isKindOfClass:NSMenu.class]&&[o numberOfItems]>5)main=o;
   NSMenu *preview=nil;for(NSMenuItem *top in main.itemArray)for(NSMenuItem *i in top.submenu.itemArray)if(i.action==@selector(rotateClockwise:))preview=top.submenu;
   Check(preview!=nil,[language stringByAppendingString:@": the Preview menu is found"]);
   NSArray *old=edits[language][@"previewactions"];
   for(NSUInteger i=0;i<old.count;i++){
    if([old[i] length]==0)continue;
    NSMenuItem *item=TSLegacyMenuItem(preview,[NSString stringWithFormat:@"%lu",(unsigned long)i+1]);
    NSString *action=NSStringFromSelector(item.action);
    for(NSMenuItem *child in item.submenu.itemArray)if([NSStringFromSelector(child.action) isEqual:old[i]])action=old[i];
    Check([action isEqual:old[i]],[NSString stringWithFormat:@"%@: Preview position %lu reaches %@, not %@",language,(unsigned long)i+1,action,old[i]]);
   }
  }
  printf("PASS: Preview menu positions of 6.00 RC5 reach the same commands in %lu languages\n",(unsigned long)edits.count);
  // Copy Format (a submenu, so skipped above) and Save Selection to File, below the Page Box submenu added in 6.01: their
  // positions of 6.00 RC5 reach the same items, the children of Copy Format by parent and child position.
  for(NSString *language in edits){
   NSNib *nib=[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:edits[language][@"nib"]] bundle:nil];NSArray *objects=nil;
   Check([nib instantiateWithOwner:NSApp topLevelObjects:&objects],language);
   NSMenu *main=nil;for(id o in objects)if([o isKindOfClass:NSMenu.class]&&[o numberOfItems]>5)main=o;
   NSMenu *preview=nil;
   for(NSMenuItem *top in main.itemArray)for(NSMenuItem *i in top.submenu.itemArray)if(i.action==NSSelectorFromString(@"rotateClockwise:"))preview=top.submenu;
   Check(preview!=nil,[language stringByAppendingString:@": the Preview menu is found"]);
   BOOL pageBox=NO;for(NSMenuItem *i in preview.itemArray)for(NSMenuItem *c in i.submenu.itemArray)if(c.action==NSSelectorFromString(@"changePreviewDisplayBox:"))pageBox=YES;
   Check(pageBox,[language stringByAppendingString:@": the Preview menu has the Page Box submenu"]);
   for(NSArray *entry in edits[language][@"previewsubmenus"]){
    NSMenuItem *parent=TSLegacyMenuItem(preview,[entry[0] stringValue]);
    Check(parent.submenu!=nil,[NSString stringWithFormat:@"%@: Preview position %@ reaches Copy Format, not %@",language,entry[0],parent.title]);
    NSArray *children=entry[1];
    for(NSUInteger j=0;j<children.count;j++){
     NSMenuItem *child=TSLegacyMenuItem(parent.submenu,[NSString stringWithFormat:@"%lu",(unsigned long)j+1]);
     Check([NSStringFromSelector(child.action) isEqual:children[j][0]]&&child.tag==[children[j][1] integerValue],
           [NSString stringWithFormat:@"%@: Preview position %@, child %lu reaches %@ %ld, not %@ %ld",language,entry[0],(unsigned long)j+1,
            children[j][0],(long)[children[j][1] integerValue],NSStringFromSelector(child.action),(long)child.tag]);
    }
   }
   NSUInteger save=[edits[language][@"previewactions"] indexOfObject:@"saveSelectionToFile:"];
   NSMenuItem *saved=TSLegacyMenuItem(preview,[NSString stringWithFormat:@"%lu",(unsigned long)save+1]);
   Check(saved.action==NSSelectorFromString(@"saveSelectionToFile:"),[NSString stringWithFormat:@"%@: Preview position %lu reaches Save Selection to File, not %@",language,(unsigned long)save+1,saved.title]);
  }
  printf("PASS: Copy Format and its children and Save Selection to File keep their Preview positions of 6.00 RC5 below Page Box in %lu languages\n",(unsigned long)edits.count);
  // Fullscreen (Old Method) is gone (6.00). A KeyEquivalents.plist that names it by its name of 5.58 or of 6.00 beta 8
  // gives its key to no item of the Window menu, in the compiled menu of every language.
  for(NSString *language in edits){
   NSNib *nib=[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:edits[language][@"nib"]] bundle:nil];NSArray *objects=nil;
   Check([nib instantiateWithOwner:NSApp topLevelObjects:&objects],language);
   NSMenu *main=nil;for(id o in objects)if([o isKindOfClass:NSMenu.class]&&[o numberOfItems]>5)main=o;
   NSMenuItem *window=nil;
   for(NSMenuItem *top in main.itemArray)for(NSMenuItem *i in top.submenu.itemArray){
    if(i.action==@selector(toggleFullScreen:))window=top;
    Check(i.action!=NSSelectorFromString(@"fullscreen:"),[language stringByAppendingString:@": Fullscreen (Old Method) is not in the menu"]);
   }
   Check(window!=nil,[language stringByAppendingString:@": the Window menu is found"]);
   for(NSString *title in @[edits[language][@"fullscreen"],edits[language][@"fullscreen600b8"]]){
    for(NSMenuItem *i in window.submenu.itemArray){i.keyEquivalent=@"";}
    Apply(main,@{window.title:@{title:@[@"9",@YES,@YES]}});
    for(NSMenuItem *i in window.submenu.itemArray)Check([i.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"%@: the former name %@ reaches no item (%@ got it)",language,title,i.title]);
   }
   // Enter Full Screen keeps Globe-F, which macOS gives it at launch: a saved key for it, by name or by its position of 5.58, changes nothing.
   NSMenuItem *fullScreen=nil;for(NSMenuItem *i in window.submenu.itemArray)if(i.action==@selector(toggleFullScreen:))fullScreen=i;
   Apply(main,@{window.title:@{fullScreen.title:@[@"9",@YES,@YES],@"4":@[@"9",@YES,@YES]}});
   Check(fullScreen!=nil && [fullScreen.keyEquivalent isEqual:@""],[language stringByAppendingString:@": a saved key for Enter Full Screen changes nothing"]);
  }
  printf("PASS: a saved key for Fullscreen (Old Method), by its name of 5.58 or of 6.00 beta 8, reaches no item in %lu languages\n",(unsigned long)edits.count);
  NSUInteger checkedWindows=0;
  // Positions saved for the Window menu of 5.58 keep a place for Fullscreen (Old Method): its own position reaches no item
  // of the menu, and the items after it are reached at their former positions.
  for(NSString *language in edits){
   NSNib *nib=[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:edits[language][@"nib"]] bundle:nil];NSArray *objects=nil;
   Check([nib instantiateWithOwner:NSApp topLevelObjects:&objects],language);
   NSMenu *main=nil;for(id o in objects)if([o isKindOfClass:NSMenu.class]&&[o numberOfItems]>5)main=o;
   NSMenu *window=nil;for(NSMenuItem *top in main.itemArray)for(NSMenuItem *i in top.submenu.itemArray)if(i.action==@selector(toggleFullScreen:))window=top.submenu;
   NSArray *old=edits[language][@"window"];NSUInteger reached=0;
   // A menu that dropped one of these items on purpose (TetsuTeXShop has no Minimize in English and Japanese) has its
   // positions moved anyway; it is left out.
   BOOL complete=YES;
   for(NSUInteger i=0;i<MIN(old.count,(NSUInteger)5);i++)
    if([old[i] length]>0 && ![old[i] isEqual:@"fullscreen:"] && [window indexOfItemWithTarget:nil andAction:NSSelectorFromString(old[i])]<0)complete=NO;
   if(!complete){printf("SKIP: %s: the Window menu lacks one of its first items of 5.58\n",language.UTF8String);continue;}
   checkedWindows++;
   // The first five items: Minimize, Zoom, Fullscreen (Old Method), Enter Full Screen and Arrange in Front (later items changed for other reasons).
   for(NSUInteger i=0;i<MIN(old.count,(NSUInteger)5);i++){
    if([old[i] length]==0)continue;
    NSMenuItem *item=TSLegacyMenuItem(window,[NSString stringWithFormat:@"%lu",(unsigned long)i+1]);
    if([old[i] isEqual:@"fullscreen:"]){
     Check(item==nil || [window indexOfItem:item]<0,[NSString stringWithFormat:@"%@: Window position %lu (Fullscreen (Old Method)) reaches no item, not %@",language,(unsigned long)i+1,item.title]);
     continue;
    }
    Check([NSStringFromSelector(item.action) isEqual:old[i]],[NSString stringWithFormat:@"%@: Window position %lu reaches %@, not %@",language,(unsigned long)i+1,NSStringFromSelector(item.action),old[i]]);
    reached++;
   }
   Check(reached>=4,[language stringByAppendingString:@": Window positions after Fullscreen (Old Method) are checked"]);
  }
  Check(checkedWindows>=10,@"Window menu positions are checked in most languages");
  printf("PASS: Window menu positions of 5.58 keep the place of Fullscreen (Old Method) in %lu languages\n",(unsigned long)checkedWindows);
 // George Grätzer's Short Course and its symbol tables moved into a submenu named like the course (6.00), and TeXShop
 // Feature Confusion back to the Help menu. A key saved for them by their names of 5.58 or of 6.00 beta 9, or by their
 // positions of 5.58, reaches the item that opens the same document, never the submenu, and no other item; the items of
 // the submenu can be named through it too.
 {
  NSUInteger names=0,positions=0,olderChecks=0;
  for(NSString *language in edits){
   NSNib *nib=[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:edits[language][@"nib"]] bundle:nil];NSArray *objects=nil;
   Check([nib instantiateWithOwner:NSApp topLevelObjects:&objects],language);
   NSMenu *main=nil;for(id o in objects)if([o isKindOfClass:NSMenu.class]&&[o numberOfItems]>5)main=o;
   // Items are known by their identifiers (TSShortcut.<action>.0): in some languages the actions go to an object the test does not have.
   NSMenuItem *help=nil;for(NSMenuItem *top in main.itemArray)for(NSMenuItem *i in top.submenu.itemArray)if([i.identifier isEqual:@"TSShortcut.displayManual:.0"])help=top;
   Check(help!=nil,[language stringByAppendingString:@": the Help menu is found"]);
   NSMutableArray<NSMenuItem *> *all=[NSMutableArray array];
   void (^__block collect)(NSMenu *)=nil;
   void (^walk)(NSMenu *)=^(NSMenu *m){for(NSMenuItem *i in m.itemArray){[all addObject:i];if(i.hasSubmenu)collect(i.submenu);}};
   collect=walk;walk(help.submenu);collect=nil;
   NSMenuItem *(^withAction)(NSString *)=^NSMenuItem *(NSString *s){for(NSMenuItem *i in all)if(!i.hasSubmenu&&[i.identifier isEqual:[NSString stringWithFormat:@"TSShortcut.%@.0",s]])return i;return nil;};
   NSDictionary *former=edits[language][@"helpformer"];
   for(NSString *selector in former)for(NSString *title in former[selector]){
    for(NSMenuItem *i in all)i.keyEquivalent=@"";
    Apply(main,@{help.title:@{title:@[@"9",@YES,@YES]}});
    NSMenuItem *target=withAction(selector);
    // TeXShop Feature Confusion is no longer an item (its comparison is a page of TeXShop Help): its names reach nothing.
    if(target)Check([target.keyEquivalent isEqual:@"9"],[NSString stringWithFormat:@"%@: the name %@ reaches %@",language,title,selector]);
    else Check([selector isEqual:@"displayTeXShopConfusion:"],[NSString stringWithFormat:@"%@: %@ is in the Help menu",language,selector]);
    for(NSMenuItem *i in all)if(i!=target)Check([i.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"%@: the name %@ reaches only %@, not %@",language,title,selector,i.title]);
    names++;
   }
   // Through the submenu by today's names.
   NSMenuItem *course=withAction(@"displayShortCourse:");
   for(NSMenuItem *i in all)i.keyEquivalent=@"";
   Apply(main,@{help.title:@{course.parentItem.title:@{course.title:@[@"7",@YES,@YES]}}});
   Check([course.keyEquivalent isEqual:@"7"]&&course.parentItem.keyEquivalent.length==0,[language stringByAppendingString:@": the course is named through its submenu"]);
   // Older Documents of TetsuTeXShop 6.00b9.1: each document by its name and its position there. The submenu is named by
   // its current name (Older Documents was renamed in some languages, such as Japanese, after 6.00 RC2).
   NSDictionary *older=edits[language][@"older"];
   NSString *olderTitle=withAction(@"displayTipsandTricks:").parentItem.title;
   for(NSArray *entry in older[@"items"])for(id key in @[[entry[0] stringValue],entry[1]]){
    for(NSMenuItem *i in all)i.keyEquivalent=@"";
    Apply(main,@{help.title:@{olderTitle:@{key:@[@"9",@YES,@YES]}}});
    NSMenuItem *target=withAction(entry[2]);
    for(NSMenuItem *i in all)Check([i.keyEquivalent isEqual:i==target?@"9":@""],[NSString stringWithFormat:@"%@: Older Documents › %@ reaches %@ only (%@ has %@)",language,key,entry[2],i.title,i.keyEquivalent]);
    olderChecks++;
   }
   // Positions of 5.58.
   NSArray *old=edits[language][@"helpactions"];
   for(NSUInteger i=0;i<old.count;i++){
    if([old[i] length]==0||withAction(old[i])==nil)continue;
    NSMenuItem *item=TSLegacyMenuItem(help.submenu,[NSString stringWithFormat:@"%lu",(unsigned long)i+1]);
    Check(item==withAction(old[i]),[NSString stringWithFormat:@"%@: Help position %lu reaches %@, not %@",language,(unsigned long)i+1,item.identifier,old[i]]);
    positions++;
   }
  }
  Check(names>=36,@"names of the course, the tables and Feature Confusion are checked in every language");
  // Source › Font: 6.00 removed its rich-text items. Positions of 5.58 still reach Show Fonts, Bigger and Smaller; the
  // positions and names of the removed items reach no item.
  NSUInteger fontPositions=0,fontNames=0;
  for(NSString *language in edits){
   NSNib *nib=[[NSNib alloc]initWithNibData:[NSData dataWithContentsOfFile:edits[language][@"nib"]] bundle:nil];NSArray *objects=nil;
   Check([nib instantiateWithOwner:NSApp topLevelObjects:&objects],language);
   NSMenu *main=nil;for(id o in objects)if([o isKindOfClass:NSMenu.class]&&[o numberOfItems]>5)main=o;
   NSMenuItem *sourceTop=nil,*fontTop=nil;
   for(NSMenuItem *top in main.itemArray)for(NSMenuItem *i in top.submenu.itemArray)
    for(NSMenuItem *c in i.submenu.itemArray)if([c.identifier isEqual:@"TSShortcut.orderFrontFontPanel:.0"]){sourceTop=top;fontTop=i;}
   Check(fontTop!=nil,[language stringByAppendingString:@": Source › Font is found"]);
   NSMenu *font=fontTop.submenu;
   Check(font.numberOfItems==4,[language stringByAppendingString:@": Source › Font has Show Fonts, a separator, Bigger and Smaller"]);
   NSArray *old=edits[language][@"fontactions"];
   for(NSUInteger i=0;i<old.count;i++){
    for(NSMenuItem *m in font.itemArray)m.keyEquivalent=@"";
    NSString *position=[NSString stringWithFormat:@"%lu",(unsigned long)i+1];
    Apply(main,@{sourceTop.title:@{fontTop.title:@{position:@[@"9",@YES,@YES]}}});
    NSMenuItem *target=nil;for(NSMenuItem *m in font.itemArray)if([old[i] length]&&[m.identifier isEqual:old[i]])target=m;
    for(NSMenuItem *m in font.itemArray)
     Check([m.keyEquivalent isEqual:m==target?@"9":@""],[NSString stringWithFormat:@"%@: Font position %@ (%@) reaches %@ only (%@ has %@)",language,position,old[i],target.identifier,m.identifier,m.keyEquivalent]);
    fontPositions++;
   }
   for(NSString *title in edits[language][@"fontremoved"]){
    for(NSMenuItem *m in font.itemArray)m.keyEquivalent=@"";
    Apply(main,@{sourceTop.title:@{fontTop.title:@{title:@[@"9",@YES,@YES]}}});
    for(NSMenuItem *m in font.itemArray)Check([m.keyEquivalent isEqual:@""],[NSString stringWithFormat:@"%@: the removed %@ reaches no item (%@ has %@)",language,title,m.identifier,m.keyEquivalent]);
    fontNames++;
   }
  }
  Check(fontPositions==156&&fontNames==83,@"13 positions and 7 names of Source › Font in 12 languages");
  printf("PASS: %lu positions of Source › Font of 5.58 reach Show Fonts, Bigger and Smaller or no item; %lu names of its removed rich-text items reach no item\n",(unsigned long)fontPositions,(unsigned long)fontNames);
  Check(olderChecks==192,@"8 documents of Older Documents by name and position in 12 languages");
  printf("PASS: %lu former names and %lu positions of 5.58 in the Help menus, and %lu names and positions in Older Documents of 6.00b9.1, reach the item that opens the same document\n",(unsigned long)names,(unsigned long)positions,(unsigned long)olderChecks);
 }
 }
 puts("PASS: Show Status Bar and Highlight Index Entries skipped in positions; Find and Replace… skipped in positions of the menus that lacked it; 12 legacy title fixtures; CJK-Latin spacing; 18 former titles with a stray space; numeric/named migration, removed entries, bounds and sibling assignments; Open Style File moved from Help to File; Abort Typesetting moved from File to Typeset; former typesetting method titles in 12 languages; Command Completion submenu entries in 12 languages reach Add to Command Completion List");
}return 0;}
