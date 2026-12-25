// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSPreferences+Panes.h"
#import "TSPrefPaneLayout.h"
#import "TSDockIconController.h"
#import "TSSettingsChangeNote.h"
#import "globals.h"
#import "TSPreferenceEffects.h"
#import "TSColorSupport.h"
#import "TSLaTeXPanelPaneController.h"
#import "TSKeyBindingsController.h"
#import "TSPreferences+LiveSettings.h"
#import "TSWindowManager.h"
#import "TSSettingsWindowController.h"
@interface TSPreferences (TestInputAPI)
- (void)configurePreferenceInputs;
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)editor;
- (void)FillInColorWells;
- (void)refreshKeyboardSettingsFromDefaults:(NSUserDefaults *)defaults;
@property(strong) TSSettingsWindowController *settingsController;
- (BOOL)commitPreferenceField:(NSControl *)field showError:(BOOL)showError reflect:(BOOL)reflect;
@end
static TSMemoryDefaults *memory;
#undef SUD
#define SUD memory

@interface TSSpellSupport:NSObject
+ (void)preferencesDidChange;
@end
@implementation TSSpellSupport
+ (void)preferencesDidChange {}
@end
static NSUInteger helpOpens, completionOpens;
@interface HelpDocuments:NSObject
- (void)displayCommentLines:(id)sender;
@end
@implementation HelpDocuments
- (void)displayCommentLines:(id)sender { helpOpens++; }
@end
@interface ApplicationDelegate:NSObject<NSApplicationDelegate>
- (void)openCommandCompletionList:(id)sender;
@end
@implementation ApplicationDelegate
- (void)openCommandCompletionList:(id)sender { completionOpens++; }
@end

@interface DetachedPaneHost:TSSettingsWindowController
@property NSDictionary *testPanes;
@end
@implementation DetachedPaneHost
- (NSView *)viewForCategoryIdentifier:(NSString *)identifier { return [self.testPanes[identifier] view]; }
@end
static NSBundle *bundle;
static id MainBundle(id receiver,SEL selector) { return bundle; }
static void Check(BOOL ok,NSString *why) { if(!ok){fprintf(stderr,"FAIL: %s\n",why.UTF8String);exit(1);} }
static id _Nonnull Required(id _Nullable value) {if(value==nil)abort();return (id _Nonnull)value;}
static NSString * _Nonnull Argument(const char *value) {return Required([NSString stringWithUTF8String:value]);}
static void RowOrder(NSView *v,NSMutableArray *rows) {
 if([v.identifier hasPrefix:@"row.catalog."]){[rows addObject:v.identifier];return;}
 for(NSView *c in v.subviews) RowOrder(c,rows);
}
static void Collect(NSView *v,NSMutableDictionary *controls) {
 if([v isKindOfClass:NSControl.class] && ![v isKindOfClass:NSImageView.class] && [v.identifier hasPrefix:@"settings."]) { Check(controls[Required(v.identifier)]==nil,[NSString stringWithFormat:@"Control occurs once: %@",v.identifier]);controls[Required(v.identifier)]=v; }
 for(NSView *c in v.subviews) Collect(c,controls);
 // The controls of a tab that is not selected are not in the view tree.
 if([v isKindOfClass:NSTabView.class])for(NSTabViewItem *item in ((NSTabView *)v).tabViewItems)if(item.view && item.view.superview==nil)Collect(item.view,controls);
}
static NSView *Find(NSView *v,NSString *key) {if([v.identifier isEqual:key])return v;for(NSView *c in v.subviews){NSView *f=Find(c,key);if(f)return f;}return nil;}
static NSUInteger HeadingCount(NSView *view) {NSUInteger count=[view.identifier hasPrefix:@"heading."]?1:0;for(NSView *child in view.subviews)count+=HeadingCount(child);return count;}
static void SaveImage(NSView *v,NSString *path){[v layoutSubtreeIfNeeded];[v display];NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];[v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];NSImage *image=[[NSImage alloc]initWithSize:v.bounds.size];[image lockFocus];[v.effectiveAppearance performAsCurrentDrawingAppearance:^{[NSColor.windowBackgroundColor setFill];NSRectFill(NSMakeRect(0,0,v.bounds.size.width,v.bounds.size.height));}];NSImage *capture=[[NSImage alloc]initWithSize:v.bounds.size];[capture addRepresentation:rep];[capture drawInRect:NSMakeRect(0,0,v.bounds.size.width,v.bounds.size.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];[image unlockFocus];NSData *tiff=image.TIFFRepresentation;if(tiff==nil)abort();NSBitmapImageRep *opaque=[[NSBitmapImageRep alloc]initWithData:tiff];[[opaque representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:path atomically:YES];}
static void Geometry(NSView *v) {
 Check(!v.window.visible,@"Window stays hidden");
 if(v.hidden) return;
 if(v.hasAmbiguousLayout){NSMutableArray *path=[NSMutableArray array];for(NSView *a=v;a;a=a.superview)[path addObject:[NSString stringWithFormat:@"%@:%@ %@",NSStringFromClass(a.class),a.identifier,NSStringFromRect(a.frame)]];Check(NO,[path componentsJoinedByString:@" <- "]);}
 // The parts AppKit puts inside a search field (its search and cancel buttons) or a text view (its drawing
 // surfaces) are not laid out by TeXShop; the document of a clip view (the text of the test document of LaTeX Panel)
 // scrolls and may be taller than it.
 for(NSView *c in [v isKindOfClass:NSSearchField.class]||[v isKindOfClass:NSTextView.class]?@[]:v.subviews){
  if([v isKindOfClass:NSClipView.class] && c==((NSClipView *)v).documentView){if(!c.hidden)Geometry(c);continue;}
  if(c.hidden)continue;
  Check(NSContainsRect(NSInsetRect(v.bounds,-1,-1),[c alignmentRectForFrame:c.frame]),[NSString stringWithFormat:@"%@ inside %@: %@ in %@",c.identifier,v.identifier,NSStringFromRect([c alignmentRectForFrame:c.frame]),NSStringFromRect(v.bounds)]);Geometry(c);
 }
 if([v isKindOfClass:NSButton.class] && ![v isKindOfClass:NSPopUpButton.class] && !v.hidden) {
  NSButton *button=(id)v;
  // A wrapping title fits when its height for the button's width does.
  if(button.cell.wraps)Check([button.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(button.frame),CGFLOAT_MAX)].height<=NSHeight(button.frame)+1,[NSString stringWithFormat:@"Wrapping button title fits %@ %.1f <= %.1f",button.title,[button.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(button.frame),CGFLOAT_MAX)].height,NSHeight(button.frame)]);
  else Check(button.imagePosition==NSImageOnly || button.cell.cellSize.width<=NSWidth(button.frame)+2,[NSString stringWithFormat:@"Button title fits %@ %.1f <= %.1f",button.title,button.cell.cellSize.width,NSWidth(button.frame)]);
 }
 if([v isKindOfClass:NSMatrix.class]) {NSMatrix *matrix=(id)v;
  for(NSInteger row=0;row<matrix.numberOfRows;row++)for(NSInteger col=0;col<matrix.numberOfColumns;col++)Check([matrix cellAtRow:row column:col].cellSize.width<=NSWidth([matrix cellFrameAtRow:row column:col])+1,@"Matrix title fits");
 }
 // Labels show their whole text: a single-line label is as wide as its text, a
 // wrapping one as tall, and neither is drawn over by another control beside it.
 if([v isKindOfClass:NSTextField.class] && !((NSTextField *)v).editable && ((NSTextField *)v).stringValue.length) {
  NSTextField *label=(id)v;NSTextFieldCell *cell=[label.cell copy];NSRect b=label.bounds;
  BOOL wraps=(cell.lineBreakMode==NSLineBreakByWordWrapping||cell.lineBreakMode==NSLineBreakByCharWrapping)&&!cell.usesSingleLineMode;
  CGFloat need=wraps?[cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(b),CGFLOAT_MAX)].height:cell.cellSize.width,have=wraps?NSHeight(b):NSWidth(b);
  // A cell of a list of what the user wrote is shortened with an ellipsis and shown whole on hover.
  BOOL shortened=cell.lineBreakMode==NSLineBreakByTruncatingTail && label.allowsExpansionToolTips && [label.enclosingScrollView.documentView isKindOfClass:NSTableView.class];
  // So is the name of a font in the narrowest pane, which is narrower than that of the smallest Settings window.
  if([label.identifier isEqual:@"settings.note-font"] && NSWidth(label.superview.superview.bounds)<530)shortened=cell.lineBreakMode==NSLineBreakByTruncatingTail && label.allowsExpansionToolTips && have>=90;
  if(!shortened)Check(need<=have+1,[NSString stringWithFormat:@"Label shows its whole text %@ \"%@\": needs %.1f, has %.1f",label.identifier,label.stringValue,need,have]);
 }
 {NSMutableArray<NSView *> *shown=[NSMutableArray array];for(NSView *c in v.subviews)if(!c.hidden && [c isKindOfClass:NSControl.class])[shown addObject:c];
  for(NSUInteger a=0;a<shown.count;a++)for(NSUInteger b=a+1;b<shown.count;b++){NSRect x=NSIntersectionRect([shown[a] alignmentRectForFrame:shown[a].frame],[shown[b] alignmentRectForFrame:shown[b].frame]);
   Check(NSWidth(x)<=1||NSHeight(x)<=1,[NSString stringWithFormat:@"Controls side by side do not overlap: %@ and %@",shown[a].identifier,shown[b].identifier]);}}
 // An input field's focus ring needs 3 points around its bezel, clear of the controls beside it, also its stepper.
 {NSMutableArray<NSView *> *shown=[NSMutableArray array];for(NSView *c in v.subviews)if(!c.hidden && [c isKindOfClass:NSControl.class])[shown addObject:c];
  for(NSView *f in shown)if([f isKindOfClass:NSTextField.class]&&((NSTextField *)f).editable&&f.focusRingType!=NSFocusRingTypeNone){NSRect ring=NSInsetRect([f alignmentRectForFrame:f.frame],-3,-3);
   for(NSView *o in shown)if(o!=f){NSRect x=NSIntersectionRect(ring,[o alignmentRectForFrame:o.frame]);
    Check(NSWidth(x)<=0.5||NSHeight(x)<=0.5,[NSString stringWithFormat:@"Focus ring of %@ has room beside %@ (%@)",f.identifier,o.identifier,NSStringFromRect(x)]);}}}
 if([v.identifier hasPrefix:@"row."]) Check(NSHeight(v.frame)>=37.5,@"Minimum row height is 38");
 if([v isKindOfClass:NSStackView.class]) {NSStackView *stack=(id)v;NSView *ancestor=stack;while(ancestor && ![ancestor.identifier isEqual:@"DockIconChoices"] && ![ancestor.identifier isEqual:@"settings.theme-list"] && ![ancestor.identifier isEqual:@"keybindings.frame"] && ![ancestor.identifier isEqual:@"droppedfiles.frame"] && ![ancestor.identifier isEqual:@"latexpanel.pane"])ancestor=ancestor.superview;Check(stack.spacing==0||stack.spacing==8||stack.spacing==18||stack.spacing==12||stack.spacing==14||stack.spacing==2||stack.spacing==6||([stack.identifier isEqual:@"settings.change-note"] && stack.spacing==4)||([stack.identifier hasPrefix:@"cell.settings."] && stack.spacing==4)||(ancestor && stack.spacing==4)||([NSStringFromClass(stack.class) isEqual:@"TSSettingsOpacityPresentation"] && stack.spacing==4),[NSString stringWithFormat:@"Compact row and section spacing: %@ %.1f",stack.identifier,stack.spacing]);}
}
int main(int argc,char **argv){@autoreleasepool{
 TSInstallAppKitIsolation();[NSApplication sharedApplication];memory=TSIsolatedAppKitDefaults;
 bundle=[NSBundle bundleWithPath:Argument(argv[1])];Check(bundle!=nil,@"Fixture bundle");
 Method mainBundleMethod=class_getClassMethod(NSBundle.class,@selector(mainBundle));if(mainBundleMethod==NULL)abort();
 method_setImplementation(mainBundleMethod,(IMP)MainBundle);
 TSPreferences *owner=[TSPreferences new];NSArray *original=[owner makeSettingsPanes];
 // SNAPSHOT_ENCODING
 NSMutableDictionary *before=[NSMutableDictionary dictionary];
 for(TSPrefPaneController *p in original)if(p.categoryIdentifier)Collect(p.view,before);
 NSMutableArray *originalCells=[NSMutableArray arrayWithArray:[(NSMatrix *)before[@"settings.621"] cells]];
 [originalCells addObjectsFromArray:[(NSMatrix *)before[@"settings.cp7-bc-avh"] cells]];
 [before removeObjectForKey:@"settings.621"];[before removeObjectForKey:@"settings.cp7-bc-avh"];
 NSDictionary *panes=[owner classifySettingsPanes:original];Check(panes.count==11,@"Eleven final categories");
 owner.noteFontTextField.stringValue=@"San Francisco - 15"; // as filled when Settings opens
 owner.settingsChangeNotes=[[TSSettingsChangeNotes alloc]initWithDefaults:memory launchValues:@{@"AutoSaveEnabled":@NO,@"FindMethod":@1} bundle:bundle];
 [owner.settingsChangeNotes attachToPanes:panes];[owner.settingsChangeNotes beginSession];
 NSDictionary *contract=[NSJSONSerialization JSONObjectWithData:Required([NSData dataWithContentsOfFile:Argument(argv[2])]) options:0 error:NULL][@"groups"];
 Check(contract.count==panes.count,@"Independent category contract covers every category");
 for(NSString *category in contract){
  NSStackView *stack=(NSStackView *)[panes[category] view].subviews.firstObject;
  NSMutableArray *actual=[NSMutableArray array];
  NSView *overview=Find([panes[category] view],@"category.header");
  Check(overview!=nil && [stack.arrangedSubviews.firstObject isEqual:overview],@"Every category starts with its overview card");
  NSTextField *summary=(NSTextField *)Find(overview,@"category.description");
  NSString *summaryKey=[category stringByAppendingString:@".summary"];
  Check([summary.stringValue isEqual:[bundle localizedStringForKey:summaryKey value:nil table:@"SettingsCategories"]] && ![summary.stringValue isEqual:summaryKey],@"Overview uses the translated category summary");
  for(NSView *group in stack.arrangedSubviews)if(![group.identifier isEqual:@"category.header"]) {
   [actual addObject:Required(group.identifier)];
   if([group isKindOfClass:TSSettingsGroupView.class])Check(Find(group,@"card.background")!=nil,@"Settings groups have a visible rounded-card presentation");
  }
  Check([actual isEqual:contract[category]],[NSString stringWithFormat:@"Category group order %@: %@",category,actual]);
 }
 NSDictionary *controlCategories=@{@"settings.hidden-settings-help":@"general",@"settings.926":@"keyboard",@"settings.cell.842":@"keyboard",@"settings.cell.843":@"keyboard",@"settings.edit-completion":@"keyboard",@"settings.o1v-YF-ekd":@"spelling",@"settings.ts-edit-spelling":@"spelling",@"settings.cell.teg-0p-Q8J":@"spelling"};
 for(NSString *identifier in controlCategories)Check(Find([panes[Required(controlCategories[identifier])] view],identifier)!=nil,[@"Planned control category: " stringByAppendingString:identifier]);
 Check(HeadingCount(Find([panes[@"documents"] view],@"group.encoding"))==1 && HeadingCount(Find([panes[@"documents"] view],@"group.saving"))==1,@"Documents has one heading for Encoding and one for Saving");
 Check([Find([panes[@"documents"] view],@"settings.5xa-en-KkV") isDescendantOf:Find([panes[@"documents"] view],@"group.encoding")],@"Encoding dialog option belongs to Encoding");
 TSDockIconController *dock=[[TSDockIconController alloc]initWithBundle:bundle defaults:memory];
 [dock installInPreferencesPane:[panes[@"general"] view]];
 Check(Find([panes[@"general"] view],@"DockIconChoices")!=nil && Find([panes[@"appearance"] view],@"DockIconChoices")==nil,@"Dock choices installed in General, not Themes");
 NSMutableDictionary *after=[NSMutableDictionary dictionary];for(NSViewController *p in panes.allValues)Collect(p.view,after);
 for(NSString *key in before){NSControl *c=before[key];BOOL retained=[c isKindOfClass:NSMatrix.class] || [c isKindOfClass:NSColorWell.class] || c.action!=NULL || ([c isKindOfClass:NSTextField.class] && ((NSTextField *)c).editable) || [@[@"settings.18",@"settings.754"] containsObject:key];if(retained)Check(c==after[key],[NSString stringWithFormat:@"Original functional control retained exactly once: %@",key]);}
 for(NSString *category in panes){
  NSMutableDictionary *categoryControls=[NSMutableDictionary dictionary];Collect([panes[category] view],categoryControls);
  for(NSString *identifier in [[categoryControls allKeys] sortedArrayUsingSelector:@selector(compare:)])printf("CONTROL %s %s\n",identifier.UTF8String,category.UTF8String);
  NSView *v=[panes[category] view];NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,1200,900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  NSView *content=w.contentView;if(content==nil)abort();[content addSubview:v];NSLayoutConstraint *width=[v.widthAnchor constraintEqualToConstant:700];[NSLayoutConstraint activateConstraints:@[width,[v.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],[v.topAnchor constraintEqualToAnchor:content.topAnchor]]];
  for(NSNumber *size in ([category isEqual:@"keyboard"] ? @[@570,@660,@700,@960] : [category isEqual:@"latexpanel"] ? @[@960,@1040] : @[@570,@700,@960]))for(NSAppearanceName appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
   width.constant=size.doubleValue;w.appearance=[NSAppearance appearanceNamed:appearance];[w.contentView layoutSubtreeIfNeeded];Geometry(v);
   if(argc>3 && (size.integerValue==570 || size.integerValue==700 || (size.integerValue==960 && [category isEqual:@"latexpanel"])))SaveImage(v,[Argument(argv[3]) stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@-%@.png",category,appearance,size]]);
   if([category isEqual:@"latexpanel"]){
    // A button chosen whose shape shows its picture: the sample of the icon stays inside the fields' right edge, and the
    // titles of the columns of shapes are whole (audit 1-9).
    TSLaTeXPanelPaneController *latex=Required([owner valueForKey:@"latexPanelPane"]);Check([latex.view isDescendantOf:v],@"The pane of LaTeX Panel is the one measured");
    [latex showGroup:@"Symbols" button:@"Symbols.42"];[latex selectShape:@"Symbols.42/emptyset"];[w.contentView layoutSubtreeIfNeeded];
    NSRect icon=[latex.iconButton convertRect:latex.iconButton.bounds toView:v],field=[latex.usageField convertRect:latex.usageField.bounds toView:v];
    Check(!latex.iconButton.hidden && NSMaxX(icon)<=NSMaxX(field)+0.5,[NSString stringWithFormat:@"The icon sample stays inside the fields at %@: %@ %@",size,NSStringFromRect(icon),NSStringFromRect(field)]);
    for(NSTableColumn *column in latex.shapeTable.tableColumns)Check(column.width>=ceil(column.headerCell.cellSize.width)+4,[NSString stringWithFormat:@"The column title %@ is whole at %@ (%.0f < %.0f)",column.title,size,column.width,column.headerCell.cellSize.width]);
    // The same shape chosen at a wider pane and kept while the pane is made narrower, then wider again (audit 2-4).
    [latex showGroup:@"Symbols" button:nil];width.constant=1100;[w.contentView layoutSubtreeIfNeeded];
    [latex showGroup:@"Symbols" button:@"Symbols.42"];[latex selectShape:@"Symbols.42/emptyset"];[w.contentView layoutSubtreeIfNeeded];
    for(NSNumber *kept in @[size,@1100,size]){
     width.constant=kept.doubleValue;[w.contentView layoutSubtreeIfNeeded];
     NSRect keptIcon=[latex.iconButton convertRect:latex.iconButton.bounds toView:v],keptField=[latex.usageField convertRect:latex.usageField.bounds toView:v];
     NSRect insert=[latex.insertButton.superview convertRect:[latex.insertButton alignmentRectForFrame:latex.insertButton.frame] toView:v];
     Check(!latex.iconButton.hidden && NSMaxX(keptIcon)<=NSMaxX(keptField)+0.5 && NSMaxX(insert)<=NSMaxX(keptField)+0.5,[NSString stringWithFormat:@"The icon sample and the rows stay inside the fields while the shape stays chosen, at %@ from 1100: %@ %@ %@",kept,NSStringFromRect(keptIcon),NSStringFromRect(insert),NSStringFromRect(keptField)]);
    }
    width.constant=size.doubleValue;[latex showGroup:@"Symbols" button:nil];[w.contentView layoutSubtreeIfNeeded];
   }
   if([category isEqual:@"editor"]){
    // A long font name, as a saved font may have, is shortened before the row's title or buttons give way.
    NSView *row=Find(v,@"row.catalog.editor.0.0");NSTextField *label=(NSTextField *)Find(row,@"label.catalog-row"),*name=(NSTextField *)Find(row,@"settings.18");
    NSButton *restore=(NSButton *)Find(row,@"settings.document-font-default"),*set=(NSButton *)Find(row,@"settings.16");
    Check(row!=nil && label!=nil && name!=nil && restore!=nil && set!=nil,@"The document font row has its title, name and both buttons");
    NSString *kept=name.stringValue;
    for(NSString *shown in @[@"American Typewriter Condensed Light - 12",@"Hiragino Kaku Gothic StdN W8 Extra Bold Condensed Italic - 288"]){
     name.stringValue=shown;[w.contentView layoutSubtreeIfNeeded];
     NSRect l=[label convertRect:label.bounds toView:row],n=[name convertRect:name.bounds toView:row],r=[restore convertRect:restore.bounds toView:row],t=[set convertRect:set.bounds toView:row],na=[name alignmentRectForFrame:name.frame];
     CGFloat word=0;for(NSString *part in [label.stringValue componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" -"]])word=MAX(word,ceil([part sizeWithAttributes:@{NSFontAttributeName:Required(label.font)}].width));
     Check(NSWidth(l)>=word && [label.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(l),CGFLOAT_MAX)].height<=NSHeight(l)+1,[NSString stringWithFormat:@"The document font row shows its whole title beside a long font name at %@: %@",size,NSStringFromRect(l)]);
     Check(NSWidth(r)>=restore.intrinsicContentSize.width-1 && NSWidth(t)>=set.intrinsicContentSize.width-1 && NSWidth(na)<=240.5,[NSString stringWithFormat:@"The document font buttons keep their width and the name is shortened at %@: %@ %@ %@",size,NSStringFromRect(n),NSStringFromRect(r),NSStringFromRect(t)]);
     Check(NSMaxX(t)<=NSWidth(row.bounds)+0.5 && NSMaxX(l)<=NSMinX(n)+0.5 && NSMaxX(n)<=NSMinX(r)+0.5 && NSMaxX(r)<=NSMinX(t)+0.5,[NSString stringWithFormat:@"The document font row's parts stay in order inside the row at %@",size]);
     Check(name.lineBreakMode==NSLineBreakByTruncatingTail && name.allowsExpansionToolTips,@"A shortened font name ends in an ellipsis and shows whole on hover");
    }
    name.stringValue=kept;[w.contentView layoutSubtreeIfNeeded];
   }
   if([category isEqual:@"spelling"]){
    // The exclusion rules button belongs to the LaTeX-aware choice, at the right end of its
    // first line in every language and width; the choice's title wraps beside it if need be.
    {NSView *row=Find(v,@"row.catalog.spelling.1.0");NSButton *radio=(NSButton *)Find(row,@"settings.ts-aware-spelling"),*edit=(NSButton *)Find(row,@"settings.ts-edit-spelling");NSView *stack=radio.superview;
     Check(row!=nil && radio!=nil && edit!=nil && Find(v,@"row.catalog.spelling.1.1")==nil && [stack.identifier isEqual:@"label.catalog-stack"],@"The exclusion rules button is in the row of its LaTeX-aware choice");
     Check([edit.title isEqual:[bundle localizedStringForKey:@"catalog.spelling.1.0.button" value:nil table:@"SettingsCategories"]] && ![edit.title isEqual:@"catalog.spelling.1.0.button"] && edit.title.length,@"The exclusion rules button has its translated title");
     NSRect e=[edit.superview convertRect:[edit alignmentRectForFrame:edit.frame] toView:row],c=[stack.superview convertRect:[stack alignmentRectForFrame:stack.frame] toView:row],line=[radio.superview convertRect:[radio alignmentRectForFrame:radio.frame] toView:row];
     CGFloat editBaseline=NSMaxY(e)-edit.firstBaselineOffsetFromTop,radioBaseline=NSMaxY(line)-radio.firstBaselineOffsetFromTop;
     NSUInteger lines=(NSUInteger)lround(NSHeight(line)/MAX(1.0,radio.intrinsicContentSize.height));
     Check(fabs(NSMaxX(e)-(NSWidth(row.bounds)-12))<1,[NSString stringWithFormat:@"The exclusion rules button is at the right end of its row: %@ in %@",NSStringFromRect(e),NSStringFromRect(row.bounds)]);
     Check(fabs(editBaseline-radioBaseline)<1 && NSMinX(e)>=NSMaxX(c)+15.5,[NSString stringWithFormat:@"The exclusion rules button is beside the first line of its choice title: %@ (baseline %.1f) and %@ (baseline %.1f)",NSStringFromRect(e),editBaseline,NSStringFromRect(line),radioBaseline]);
     Check(!NSIntersectsRect(NSInsetRect(e,-1,-1),c),[NSString stringWithFormat:@"The exclusion rules button does not cover its choice or description: %@ and %@",NSStringFromRect(e),NSStringFromRect(c)]);
     Check(radio.cell.wraps && [radio.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(line),CGFLOAT_MAX)].height<=NSHeight(line)+1,[NSString stringWithFormat:@"The LaTeX-aware choice shows its whole title: %.1f wide, %.1f high",NSWidth(line),NSHeight(line)]);
     Check(lines==1 || size.integerValue<960,@"At a wide window the LaTeX-aware choice title is one line in every language");
     if([appearance isEqual:NSAppearanceNameAqua])printf("SPELLING-BUTTON %s title-lines=%lu\n",size.stringValue.UTF8String,(unsigned long)lines);}
    for(NSString *key in @[@"settings.cell.teg-0p-Q8J",@"settings.cell.3eF-XA-ahc",@"settings.cell.8Wq-gx-FqO"]){NSView *row=Find(v,key);while(row && ![row.identifier hasPrefix:@"row."])row=row.superview;Check(row!=nil,@"Spelling child has a catalog row");NSView *label=Find(row,@"label.catalog-row");if(label)Check(fabs(NSMinX([label.superview convertRect:[label alignmentRectForFrame:label.frame] toView:row])-36)<1,[NSString stringWithFormat:@"Spelling child %@ label is indented 24 points: %@",key,NSStringFromRect([label convertRect:label.bounds toView:row])]);}
   }
  }
  printf("CATEGORY %s height=%.0f\n",category.UTF8String,NSHeight(v.frame));
  [v removeFromSuperview];
 }
 NSBox *bindings=(NSBox *)Find([panes[@"keyboard"] view],@"group.bindings");
 NSString *bindingsTitle=[bundle localizedStringForKey:@"group.bindings.title" value:nil table:@"SettingsCategories"];
 Check([bindings.accessibilityLabel isEqual:bindingsTitle],@"Bindings heading follows approved catalog");
 ApplicationDelegate *appDelegate=[ApplicationDelegate new];NSApp.delegate=appDelegate;
 for(NSString *identifier in @[@"settings.edit-completion",@"settings.hidden-settings-help"]) {
  NSButton *button=after[identifier];Check(button!=nil,@"Editor/help button exists");
  Check([button sendAction:button.action to:button.target],@"Editor/help action reaches its intended owner");
 }
 Check(completionOpens==1 && helpOpens==1,@"All moved editor/help actions route once without a visible panel");
 Check(owner.settingsHelpDocuments!=nil,@"Lazily created helper owners are retained");
 // Key bindings are edited in the list in the Key Bindings group, not in a window.
 Check(after[@"settings.edit-bindings"]==nil && owner.keyBindings!=nil && [Find(bindings,@"settings.key-bindings") isEqual:owner.keyBindings.view] && [owner.keyBindings.view isDescendantOf:bindings] && Find(bindings,@"keybindings.table")!=nil,@"The key binding list is embedded in the Key Bindings group");
 // Dispatch through the migrated control and original typed owner, using the
 // production action body. A copied cell or lost target must fail here.
 NSDictionary *writes=@{@"cgA-o7-Bdw":@"MakeatletterEnabled",@"f1k-jx-ley":@"expl3SyntaxColoring",@"840":@"ParensMatchingEnabled",@"841":@"SpellCheckEnabled",@"842":@"AutoCompleteEnabled",@"843":@"BibDeskCompletion",@"844":@"AcceptFirstMouse",@"845":@"LineNumberEnabled",@"846":@"RightJustify",@"XoX-gZ-pO3":@"TagMenuInMenuBar",@"PhR-Vr-jce":@"AutomaticSpellingCorrectionEnabled",@"CPb-hk-Gqb":@"EditorCanAddBrackets",@"teg-0p-Q8J":@"TurnOffCommandSpellCheck",@"3eF-XA-ahc":@"TurnOffParameterSpellCheck",@"8Wq-gx-FqO":@"TurnOffCommentSpellCheck"};
 for(NSString *identifier in writes) {
  NSButton *button=after[[@"settings.cell." stringByAppendingString:identifier]];
  Check([originalCells containsObject:Required(button.cell)],@"Migrated button uses the original cell");
  Check(button!=nil && button.target!=nil && button.action!=NULL,@"Migrated cell retains an action and typed owner");
  NSSwitch *toggle=(NSSwitch *)Find(button.superview,[@"toggle." stringByAppendingString:Required(button.identifier)]);
  Check([toggle isKindOfClass:NSSwitch.class],@"Individual boolean settings use a native switch");
  Check(button.hidden && !button.isAccessibilityElement,@"Original button is retained without a duplicate accessibility control");
  for(NSNumber *value in @[@YES,@NO,@YES]) {
   button.enabled=value.boolValue; Check(toggle.enabled==value.boolValue,@"Programmatic dependency updates reach the native switch");
   button.state=value.boolValue;Check(toggle.state==button.state,@"Programmatic profile/default updates reach the native switch");
   [memory.values removeAllObjects];button.enabled=YES;toggle.state=value.boolValue;
   Check([toggle sendAction:toggle.action to:toggle.target],@"Native switch dispatches through its original control");
   Check(memory.values.count==1 && [memory.values[Required(writes[identifier])] isEqual:Required(value)],@"Native switch preserves the original key and writes once");
   Check(button.state==toggle.state,@"Native switch updates original cell state");
   [memory.values removeAllObjects];button.enabled=YES;button.state=value.boolValue;
   Check([button sendAction:button.action to:button.target],@"Migrated action dispatches");
   Check(memory.values.count==1 && [memory.values[Required(writes[identifier])] isEqual:Required(value)],[NSString stringWithFormat:@"%@ saves only %@: %@",identifier,writes[identifier],memory.values]);
  }
 }
 // Keyboard: the mark switch follows the completion trigger in Command Completion; the BibDesk
 // switch is the only row of Label and Citation Key Completion and still saves BibDeskCompletion.
 {
  NSView *keyboard=[panes[@"keyboard"] view],*completion=Find(keyboard,@"group.completion"),*labels=Find(keyboard,@"group.labelcompletion");
  NSMutableArray *completionRows=[NSMutableArray array],*labelRows=[NSMutableArray array];RowOrder(Required(completion),completionRows);RowOrder(Required(labels),labelRows);
  Check([completionRows isEqual:@[@"row.catalog.keyboard.1.0",@"row.catalog.keyboard.1.3",@"row.catalog.keyboard.1.2"]],[NSString stringWithFormat:@"Command Completion rows: %@",completionRows]);
  Check([labelRows isEqual:@[@"row.catalog.keyboard.3.0"]],[NSString stringWithFormat:@"Label and Citation Key Completion rows: %@",labelRows]);
  Check([Find(labels,@"settings.cell.843") isDescendantOf:Find(labels,@"row.catalog.keyboard.3.0")] && Find(completion,@"settings.cell.843")==nil,@"The BibDesk switch moved to Label and Citation Key Completion");
  NSString *labelsTitle=[bundle localizedStringForKey:@"group.labelcompletion.title" value:nil table:@"SettingsCategories"];
  Check([labels.accessibilityLabel isEqual:labelsTitle] && ![labelsTitle isEqual:@"group.labelcompletion.title"],@"Label and Citation Key Completion has its translated heading");
  NSButton *marks=after[@"settings.completion-mark-keys"];NSSwitch *toggle=(NSSwitch *)Find(marks.superview,@"toggle.settings.completion-mark-keys");
  Check([marks isDescendantOf:Find(completion,@"row.catalog.keyboard.1.3")] && [toggle isKindOfClass:NSSwitch.class],@"The mark switch is a native switch in its Command Completion row");
  NSString *marksTitle=[bundle localizedStringForKey:@"catalog.keyboard.1.3.title" value:nil table:@"SettingsCategories"];
  Check([marks.title isEqual:marksTitle] && ![marksTitle isEqual:@"catalog.keyboard.1.3.title"] && Find(Find(completion,@"row.catalog.keyboard.1.3"),@"note.catalog-row")==nil,@"The mark switch has its translated title and no note");
  for(NSNumber *value in @[@NO,@YES,@NO]){
   [memory.values removeAllObjects];toggle.state=value.boolValue;
   Check([toggle sendAction:toggle.action to:toggle.target],@"The mark switch dispatches");
   Check(memory.values.count==1 && [memory.values[CommandCompletionAlternateMarkShortcutKey] isEqual:value],[NSString stringWithFormat:@"The mark switch saves only CommandCompletionAlternateMarkShortcut: %@",memory.values]);
  }
  // Opening Settings reads the value with boolForKey: no value is on (the factory default), and the
  // string NO and every false value are off.
  for(NSArray *entry in @[@[@"NO",@NO],@[@"YES",@YES],@[@NO,@NO],@[@YES,@YES],@[@0,@NO],@[@1,@YES],@[@"0",@NO]]){
   [memory.values removeAllObjects];[memory setObject:entry[0] forKey:CommandCompletionAlternateMarkShortcutKey];
   [owner refreshKeyboardSettingsFromDefaults:(NSUserDefaults *)memory];
   Check(marks.state==([entry[1] boolValue]?NSControlStateValueOn:NSControlStateValueOff) && toggle.state==marks.state,[NSString stringWithFormat:@"Stored %@ shows the mark switch %@",entry[0],entry[1]]);
  }
  [memory.values removeAllObjects];[memory setObject:@YES forKey:CommandCompletionAlternateMarkShortcutKey];
 }
 if(argc>3){
  [memory.values removeAllObjects];[memory.values addEntriesFromDictionary:@{@"TeXAwareSpellChecking":@NO,@"PdfMagnification":@1,@"Encoding":@"UTF-8",@"AutoSaveEnabled":@NO,@"FindMethod":@1}];
  [owner.settingsChangeNotes beginSession];owner.settingsChangeNotes.hasPDFWindow=^BOOL{return YES;};owner.settingsChangeNotes.hasSourceWindow=^BOOL{return YES;};
  NSArray *cases=@[@[@"preview",@"row.catalog.preview.0.2",@"PdfMagnification",@1.5],@[@"documents",@"row.catalog.documents.0.0",@"Encoding",@"MacOSRoman"],@[@"documents",@"row.catalog.documents.1.0",@"AutoSaveEnabled",@YES],@[@"editor",@"row.catalog.editor.7.0",@"FindMethod",@2]];
  for(NSArray *entry in cases){
   NSView *pane=[panes[entry[0]] view];NSWindow *window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,700,900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
   NSView *host=window.contentView;if(!host)abort();[host addSubview:pane];NSLayoutConstraint *width=[pane.widthAnchor constraintEqualToConstant:570];[NSLayoutConstraint activateConstraints:@[width,[pane.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],[pane.topAnchor constraintEqualToAnchor:host.topAnchor]]];
   [host layoutSubtreeIfNeeded];NSView *row=Find(pane,entry[1]);CGFloat normal=NSHeight(row.frame);
   id previous=[owner.settingsChangeNotes currentValueForKey:entry[2]];[memory setObject:entry[3] forKey:entry[2]];[owner.settingsChangeNotes recordUserChangeForKey:entry[2] previousValue:previous];
   for(NSAppearanceName appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){
    window.appearance=[NSAppearance appearanceNamed:appearance];[host layoutSubtreeIfNeeded];Geometry(row);
    Check(NSHeight(row.frame)>normal,@"Showing a note expands only its row");
    TSSettingsChangeNote *shownNote=(id)Find(row,@"settings.change-note");
    Check(NSWidth(shownNote.frame)>=160 && NSHeight(shownNote.frame)<100,[NSString stringWithFormat:@"Note %@ uses readable horizontal lines: %@",entry[2],NSStringFromRect(shownNote.frame)]);
    SaveImage(row,[Argument(argv[3]) stringByAppendingPathComponent:[NSString stringWithFormat:@"note-%@-%@.png",entry[2],appearance]]);
   }
   [memory setObject:previous forKey:entry[2]];[owner.settingsChangeNotes recordUserChangeForKey:entry[2] previousValue:entry[3]];[host layoutSubtreeIfNeeded];Check(fabs(NSHeight(row.frame)-normal)<1,@"Hiding a note restores compact row height");
   [pane removeFromSuperview];width.active=NO;
  }
  [owner.settingsChangeNotes endSession];
 }
 // Action path through the real migrated spelling controls and production note manager.
 [memory setBool:NO forKey:@"TeXAwareSpellChecking"];[owner.settingsChangeNotes beginSession];
 NSView *spellRow=Find([panes[@"spelling"] view],@"row.catalog.spelling.1.0");
 NSButton *aware=after[@"settings.ts-aware-spelling"],*legacy=after[@"settings.legacy-spelling"];
 aware.state=NSControlStateValueOn;[aware sendAction:aware.action to:aware.target];Check([memory boolForKey:@"TeXAwareSpellChecking"] && spellRow!=nil && Find(spellRow,@"settings.change-note")==nil,@"Spelling action shows no note");
 legacy.state=NSControlStateValueOn;[legacy sendAction:legacy.action to:legacy.target];Check(![memory boolForKey:@"TeXAwareSpellChecking"] && Find(spellRow,@"settings.change-note")==nil,@"Reverse spelling action shows no note");
 [owner.settingsChangeNotes endSession];
 // Production encoding action and numeric edit/commit paths.
 [memory setObject:@"UTF-8 Unicode" forKey:EncodingKey];[memory setDouble:1 forKey:PdfMagnificationKey];[owner.settingsChangeNotes beginSession];
 __block BOOL sourceOpen=NO,pdfOpen=NO;owner.settingsChangeNotes.hasSourceWindow=^BOOL{return sourceOpen;};owner.settingsChangeNotes.hasPDFWindow=^BOOL{return pdfOpen;};
 NSPopUpButton *encoding=after[@"settings.262"];if(!encoding)encoding=[owner valueForKey:@"defaultEncodeMatrix"];
 [encoding removeAllItems];[encoding addItemWithTitle:@"UTF-8"];encoding.lastItem.tag=NSUTF8StringEncoding;[encoding addItemWithTitle:@"Mac Roman"];encoding.lastItem.tag=NSMacOSRomanStringEncoding;
 TSSettingsChangeNote *encodingNote=(id)Find(Find([panes[@"documents"] view],@"row.catalog.documents.0.0"),@"settings.change-note");
 [encoding selectItemWithTag:NSMacOSRomanStringEncoding];[owner encodingChanged:encoding];Check(encodingNote.hidden,@"Encoding action without source stays quiet");
 sourceOpen=YES;[encoding selectItemWithTag:NSUTF8StringEncoding];[owner encodingChanged:encoding];Check(encodingNote.hidden,@"Original encoding stays quiet");
 [encoding selectItemWithTag:NSMacOSRomanStringEncoding];[owner encodingChanged:encoding];Check(!encodingNote.hidden,@"Production encoding action shows inline warning");
 [owner configurePreferenceInputs];NSTextField *magnification=[owner valueForKey:@"magTextField"];
 TSSettingsChangeNote *zoomNote=(id)Find(Find([panes[@"preview"] view],@"row.catalog.preview.0.2"),@"settings.change-note");
 {
  // The zoom row holds the field and its percent sign; ending its editing saves it.
  NSView *zoomRow=Find([panes[@"preview"] view],@"row.catalog.preview.0.2");NSMutableArray *pending=[NSMutableArray arrayWithObject:Required(zoomRow)];NSUInteger buttons=0;BOOL unit=NO;
  while(pending.count){NSView *view=pending.lastObject;[pending removeLastObject];if([view isKindOfClass:NSButton.class])buttons++;if(view!=magnification && [view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqual:@"%"])unit=YES;[pending addObjectsFromArray:view.subviews];}
  Check(buttons==0 && unit && [magnification isDescendantOf:zoomRow] && magnification.delegate==(id)owner,@"Magnification row has its field and percent sign, no button, and the field saves when its editing ends");
 }
 magnification.stringValue=@"125";[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:magnification]];
 Check([owner commitPreferenceField:magnification showError:NO reflect:YES] && fabs([memory doubleForKey:PdfMagnificationKey]-1.25)<0.00001 && zoomNote.hidden,@"Production zoom commit saves percentage and stays quiet without preview");
 pdfOpen=YES;magnification.stringValue=@"125";[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:magnification]];[owner commitPreferenceField:magnification showError:NO reflect:YES];Check(zoomNote.hidden,@"Production same-value commit is quiet");
 magnification.stringValue=@"150";[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:magnification]];Check([owner control:magnification textShouldEndEditing:[NSText new]] && !zoomNote.hidden && fabs([memory doubleForKey:PdfMagnificationKey]-1.5)<0.00001,@"Ending magnification editing shows note after saving");
 magnification.stringValue=@"100";[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:magnification]];Check([owner control:magnification textShouldEndEditing:[NSText new]] && zoomNote.hidden,@"Ending magnification editing clears note at opening value");
 [owner.settingsChangeNotes endSession];
 // Return commits through the actual NSTextField delegate and clamps percentages.
 magnification.stringValue=@"900";[owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:magnification]];
 Check([owner control:magnification textShouldEndEditing:[NSText new]],@"Return permits a normalized valid percentage");
 Check([memory doubleForKey:PdfMagnificationKey]==4 && [magnification.stringValue isEqual:@"400"],@"Return normalizes 900 percent to the permitted 400 percent");
 // Grayscale and named/catalog colors must be converted before RGB components are saved.
 NSColorWell *cursor=[owner valueForKey:@"BlockCursorColorWell"];
 for(NSColor *color in @[[NSColor colorWithCalibratedWhite:0.37 alpha:0.6],NSColor.systemRedColor]) {
  cursor.color=color;@try {[owner BlockCursorColorChanged:cursor];} @catch(NSException *exception){Check(NO,@"Cursor action stores converted RGB from its sender");}NSColor *rgb=[color colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
  Check(!cursor.supportsAlpha,@"The block cursor color offers no opacity");
  Check(fabs([memory doubleForKey:BlockCursorRKey]-rgb.redComponent)<0.0001 && fabs([memory doubleForKey:BlockCursorGKey]-rgb.greenComponent)<0.0001 && fabs([memory doubleForKey:BlockCursorBKey]-rgb.blueComponent)<0.0001,@"Cursor action stores converted RGB from its sender");
  // The block cursor well is opaque; a theme well whose opacity is used keeps alpha.
  NSColorWell *themeWell=[NSColorWell new];themeWell.supportsAlpha=YES;themeWell.color=color;
  NSMutableDictionary *theme=[NSMutableDictionary dictionary];@try {[[TSColorSupport sharedInstance] changeColorValueInDictionary:theme forKey:@"probe" fromColorWell:themeWell];} @catch(NSException *exception){Check(NO,@"Theme wells store converted RGBA");}NSArray *saved=theme[@"probe"];
  Check(saved.count==4 && fabs([saved[0] doubleValue]-rgb.redComponent)<0.0001 && fabs([saved[1] doubleValue]-rgb.greenComponent)<0.0001 && fabs([saved[2] doubleValue]-rgb.blueComponent)<0.0001 && fabs([saved[3] doubleValue]-rgb.alphaComponent)<0.0001,@"Theme wells store converted RGBA");
 }
 // The Themes pane is detached; an unreadable theme still disables all of its wells.
 DetachedPaneHost *detached=[[DetachedPaneHost alloc]initWithDefaults:memory];detached.testPanes=panes;owner.settingsController=detached;
 [owner setValue:nil forKey:@"EditingColors"];[owner FillInColorWells];
 NSUInteger disabledWells=0;for(NSControl *control in after.allValues)if([control isKindOfClass:NSColorWell.class] && control.action!=@selector(BlockCursorColorChanged:)){Check(!control.enabled,@"Unreadable theme disables offscreen color wells");disabledWells++;}
 Check(disabledWells>=30 && cursor.enabled,@"Theme disabling covers all theme wells and preserves independent cursor color");
 [owner setAllThemeEditingEnabled:YES];for(NSControl *control in after.allValues)if([control isKindOfClass:NSColorWell.class]){
  // The selection well stays off while its system color switch is on (the default of a theme without the switch).
  if(control.action==@selector(SourceSelectionColorChanged:))Check(!control.enabled,@"The selection well stays off while the system color is used");
  else Check(control.enabled,@"Theme wells can be enabled again");}owner.settingsController=nil;
 // Saving a PDF frame must update its own selection and preserve the source selection/value.
 NSWindow *pdf=[[NSWindow alloc]initWithContentRect:NSMakeRect(25,30,400,350) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
 [[TSWindowManager sharedInstance] setValue:pdf forKey:@"activePDFWindow"];
 NSMatrix *sourcePosition=[owner valueForKey:@"sourceWindowPosMatrix"],*pdfPosition=[owner valueForKey:@"pdfWindowPosMatrix"];
 [sourcePosition selectCellWithTag:1];[pdfPosition selectCellWithTag:1];[memory setInteger:1 forKey:DocumentWindowPosModeKey];[memory setObject:@"source sentinel" forKey:DocumentWindowFixedPosKey];
 [owner currentPdfWindowPosDefault:nil];
 Check(sourcePosition.selectedCell.tag==1 && [memory integerForKey:DocumentWindowPosModeKey]==1 && [[memory stringForKey:DocumentWindowFixedPosKey] isEqual:@"source sentinel"],@"Saving PDF position preserves source selection and value");
 Check(pdfPosition.selectedCell.tag==PdfWindowPosFixed && [memory integerForKey:PdfWindowPosModeKey]==PdfWindowPosFixed && [[memory stringForKey:PdfWindowFixedPosKey] isEqual:pdf.stringWithSavedFrame],@"Saving PDF position selects and stores PDF fixed position");
 [[TSWindowManager sharedInstance] setValue:nil forKey:@"activePDFWindow"];
 // Radio actions are dispatched through the actual targets without a window.
 for(NSNumber *method in @[@NO,@YES,@NO,@YES]) {
  NSButton *choice=after[method.boolValue?@"settings.ts-aware-spelling":@"settings.legacy-spelling"];
  [memory.values removeAllObjects];
  [memory.values addEntriesFromDictionary:@{@"TurnOffCommandSpellCheck":@NO,@"TurnOffParameterSpellCheck":@YES,@"TurnOffCommentSpellCheck":@YES,@"sentinel":@"keep"}];
  NSMutableDictionary *expected=[memory.values mutableCopy];expected[@"TeXAwareSpellChecking"]=method;
  choice.state=NSControlStateValueOn;
  Check([choice sendAction:choice.action to:choice.target],@"Spelling radio action dispatches");
  Check([memory.values isEqual:expected],@"Radio writes only the selected method, retaining nondefault child values");
  Check([memory boolForKey:@"TeXAwareSpellChecking"]==method.boolValue,@"Radio choice is saved");
  Check(((NSButton *)after[@"settings.ts-aware-spelling"]).state==method.boolValue && ((NSButton *)after[@"settings.legacy-spelling"]).state==!method.boolValue,@"Exactly one spelling method is selected");
 }
 NSDictionary *families=@{@"settings.RtB-ZN-uCk":@[@"settings.Wrg-WR-c6H",@"settings.l7y-UX-7WO",@"settings.uve-Zu-06Q"],@"settings.437":@[@"settings.434"],@"settings.RVR-YO-Xhy":@[@"settings.jhC-up-cya"]};
 for(NSString *parent in families)for(NSNumber *value in @[@YES,@NO,@YES]) {
  [memory.values removeAllObjects];[memory.values addEntriesFromDictionary:@{@"KeepBackup":@YES,@"sentinel":@"keep"}];
  NSPopUpButton *popup=after[@"settings.434"];Check(popup.numberOfItems>1,@"Popup has a nondefault choice");[popup selectItemAtIndex:popup.numberOfItems-1];
  NSInteger selected=popup.indexOfSelectedItem;
  NSButton *backup=after[@"settings.jhC-up-cya"];backup.state=NSControlStateValueOn;
  NSButton *button=after[parent];button.state=value.boolValue;
  NSMutableDictionary *expectedWrites=[memory.values mutableCopy];
  NSString *parentKey=[parent isEqual:@"settings.RtB-ZN-uCk"]?BlockCursorKey:[parent isEqual:@"settings.437"]?PdfColorMapKey:AutoSaveEnabledKey;
  expectedWrites[parentKey]=value;
  BOOL expected=[parent isEqual:@"settings.RVR-YO-Xhy"]?!value.boolValue:value.boolValue;
  for(NSString *child in families[parent])((NSControl *)after[child]).enabled=!expected;
  Check([button sendAction:button.action to:button.target],@"Parent action dispatches through original owner");
  Check([memory.values isEqual:expectedWrites],@"Parent action writes only its own key");
  Check(popup.indexOfSelectedItem==selected && backup.state==NSControlStateValueOn,@"Nondefault dependent UI values survive parent actions");
  for(NSString *child in families[parent])Check(((NSControl *)after[child]).enabled==([parent isEqual:@"settings.RtB-ZN-uCk"]?YES:expected),@"Parent action respects global versus per-document dependencies");
 }
 for(NSString *parent in @[@"settings.G6V-Sw-jFT",@"settings.MBq-SG-G54"]) {
  NSButton *button=after[parent];BOOL expected=button.tag!=0;
  for(NSString *child in @[@"settings.iRm-g2-CpD",@"settings.zvK-4Q-HJ5"])((NSControl *)after[child]).enabled=!expected;
  Check([button sendAction:button.action to:button.target],@"Unified window action dispatches");
  for(NSString *child in @[@"settings.iRm-g2-CpD",@"settings.zvK-4Q-HJ5"])Check(((NSControl *)after[child]).enabled,@"Source position remains editable for per-document combined windows");
 }
 // Individual and profile changes share a single notification dependency table.
 __block NSMutableArray<NSString *> *received=[NSMutableArray array];
 id observer=[NSNotificationCenter.defaultCenter addObserverForName:nil object:owner queue:nil usingBlock:^(NSNotification *n){[received addObject:n.name];}];
 NSDictionary *actionEffects=@{@"settings.cell.cgA-o7-Bdw":@"NeedsForRecolorNotification",@"settings.cell.f1k-jx-ley":@"NeedsForRecolorNotification",@"settings.cell.842":@"DocumentAutoCompleteNotification",@"settings.cell.843":@"DocumentBibDeskCompleteNotification",@"settings.cell.teg-0p-Q8J":@"NeedsForRecolorNotification",@"settings.cell.3eF-XA-ahc":@"NeedsForRecolorNotification",@"settings.cell.8Wq-gx-FqO":@"NeedsForRecolorNotification"};
 for(NSString *controlID in actionEffects){NSButton *button=after[controlID];[received removeAllObjects];button.state=!button.state;[button sendAction:button.action to:button.target];Check([received isEqual:@[Required(actionEffects[controlID])]],@"Individual action sends exactly the approved runtime notification");}
 NSButton *invisible=[owner valueForKey:@"showInvisibleCharactersButton"];[received removeAllObjects];invisible.state=!invisible.state;[owner showInvisibleCharacterButtonPressed:invisible];Check([received isEqual:@[@"NeedsForRecolorNotification"]],@"Invisible-character default requests recoloring");
 [received removeAllObjects];TSPostPreferenceNotifications([NSSet setWithArray:@[expl3SyntaxColoringKey,ShowInvisibleCharactersEnabledKey,SpaceCharacterKindKey]],owner);
 Check([received isEqual:@[@"NeedsForRecolorNotification"]],@"Profile batch coalesces the same recolor effects once");
 [NSNotificationCenter.defaultCenter removeObserver:observer];
 // Every parent value changes availability only; child state survives both ways.
 for(NSNumber *value in @[@YES,@NO,@YES]){
  BOOL on=value.boolValue;for(NSString *key in @[BlockCursorKey,PdfColorMapKey,SourceAndPreviewInSameWindowKey,AutoSaveEnabledKey,@"TeXAwareSpellChecking"])[memory setBool:on forKey:key];
  NSPopUpButton *popup=after[@"settings.434"];[popup selectItemAtIndex:popup.numberOfItems-1];NSInteger selected=popup.indexOfSelectedItem;
  NSDictionary *saved=[memory.values copy];[owner updateSettingsDependenciesFromDefaults:memory];[owner updateSpellingControlsFromDefaults:memory];
  Check(popup.indexOfSelectedItem==selected,@"Dependency refresh keeps popup display");
  for(NSString *key in @[@"settings.Wrg-WR-c6H",@"settings.l7y-UX-7WO",@"settings.uve-Zu-06Q",@"settings.434",@"settings.iRm-g2-CpD",@"settings.zvK-4Q-HJ5",@"settings.ts-edit-spelling"])Check([(NSControl *)after[key] isEnabled]==([@[@"settings.434",@"settings.ts-edit-spelling"] containsObject:key]?on:YES),[@"Dependency follows approved scope: " stringByAppendingString:key]);
  Check([(NSControl *)after[@"settings.jhC-up-cya"] isEnabled]==!on,@"Backup depends on autosave off");
  for(NSString *key in @[@"settings.cell.teg-0p-Q8J",@"settings.cell.3eF-XA-ahc",@"settings.cell.8Wq-gx-FqO"])Check([(NSControl *)after[key] isEnabled]==!on,@"Legacy children use the legacy method");
  for(NSString *key in @[@"settings.cell.cgA-o7-Bdw",@"settings.cell.f1k-jx-ley",@"settings.cell.845",@"settings.949"])Check([(NSControl *)after[key] isEnabled],@"Independent settings stay available");
  Check([saved isEqual:memory.values],@"Dependencies never rewrite saved values");
 }
 puts("PASS: eleven categories, complete control migration, geometry and dependency state");
}return 0;}
