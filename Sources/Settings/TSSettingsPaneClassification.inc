// SPDX-License-Identifier: GPL-2.0-or-later
// The approved catalog describes presentation; original controls own all values/actions.
#include "TSSettingsCatalogLayout.inc"
static id TSCatalogRequired(id value) { if(value==nil) [NSException raise:NSInternalInconsistencyException format:@"Incomplete settings catalog"]; return value; }
static NSMutableArray<NSView *> *TSCatalogGroupPopups;
@interface TSSettingsPaneComposer : NSObject
+ (NSDictionary<TSSettingsCategoryID, NSViewController *> *)compose:(NSArray<TSPrefPaneController *> *)panes preferences:(TSPreferences *)preferences;
@end
@implementation TSSettingsPaneComposer
+ (void)collect:(NSView *)view into:(NSMutableDictionary<NSString *, NSView *> *)views
{
    NSString *identifier=view.identifier;if(identifier)views[identifier]=view;
    for(NSView *child in view.subviews)[self collect:child into:views];
    // The views of the tab items that are not selected are not in the view tree.
    if([view isKindOfClass:NSTabView.class])for(NSTabViewItem *item in ((NSTabView *)view).tabViewItems)if(item.view && item.view.superview==nil)[self collect:item.view into:views];
}
+ (NSView *)take:(NSString *)identifier from:(NSMutableDictionary<NSString *, NSView *> *)views
{
    NSView *view=views[identifier];
    if(!view)[NSException raise:NSInternalInconsistencyException format:@"Missing catalog control %@",identifier];
    [views removeObjectForKey:identifier];[view removeFromSuperview];[view removeConstraints:view.constraints];
    view.translatesAutoresizingMaskIntoConstraints=NO;view.hidden=NO;
    if([view isKindOfClass:NSControl.class])view.accessibilityElement=YES;
    return view;
}
+ (void)splitMatrix:(NSMatrix *)matrix identifiers:(NSArray<NSString *> *)identifiers into:(NSMutableDictionary<NSString *, NSView *> *)views
{
    NSArray<NSCell *> *cells=[matrix.cells copy];
    if(cells.count!=identifiers.count)[NSException raise:NSInternalInconsistencyException format:@"Unexpected settings matrix cells"];
    while(matrix.numberOfRows)[matrix removeRow:0];[matrix removeFromSuperview];
    for(NSUInteger i=0;i<cells.count;i++){NSButton *button=[NSButton new];button.cell=cells[i];button.identifier=identifiers[i];views[identifiers[i]]=button;}
}
+ (NSTextField *)label:(NSString *)text small:(BOOL)small
{
    TSSettingsLabel *label=[TSSettingsLabel wrappingLabelWithString:text];label.translatesAutoresizingMaskIntoConstraints=NO;
    label.font=[NSFont systemFontOfSize:small?NSFont.smallSystemFontSize:NSFont.systemFontSize];
    label.enabledTextColor=small?NSColor.secondaryLabelColor:NSColor.labelColor;
    [label setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];return label;
}
+ (NSView *)horizontal:(NSArray<NSView *> *)views spacing:(CGFloat)spacing
{
    NSStackView *stack=[TSPrefPaneLayout stackWithViews:views orientation:NSUserInterfaceLayoutOrientationHorizontal];stack.spacing=spacing;return stack;
}
+ (void)prepare:(NSView *)view
{
    view.translatesAutoresizingMaskIntoConstraints=NO;
    if([view isKindOfClass:NSPopUpButton.class] || [view isKindOfClass:NSButton.class]) {
        ((NSControl *)view).controlSize=NSControlSizeRegular;
        ((NSControl *)view).font=[NSFont systemFontOfSize:NSFont.systemFontSize];
    }
    if([view isKindOfClass:NSColorWell.class]){
        ((NSColorWell *)view).colorWellStyle=NSColorWellStyleMinimal;
        [view.widthAnchor constraintEqualToConstant:44].active=YES;[view.heightAnchor constraintEqualToConstant:24].active=YES;
    }
    if([view isKindOfClass:NSTextField.class] && ((NSTextField *)view).editable){
        view.accessibilityIdentifier=@"settings.user-data";
        [view setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [view setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
}
+ (NSGridView *)grid:(NSArray<NSView *> *)cells columns:(NSUInteger)columns spacing:(CGFloat)spacing
{
    NSMutableArray *rows=[NSMutableArray array];
    for(NSUInteger i=0;i<cells.count;i+=columns){NSMutableArray *row=[NSMutableArray array];for(NSUInteger j=0;j<columns;j++)[row addObject:i+j<cells.count?cells[i+j]:NSGridCell.emptyContentView];[rows addObject:row];}
    NSGridView *grid=[NSGridView gridViewWithViews:rows];grid.translatesAutoresizingMaskIntoConstraints=NO;grid.columnSpacing=spacing;grid.rowSpacing=10;grid.rowAlignment=NSGridRowAlignmentFirstBaseline;return grid;
}
// Three columns share the width of the group equally, so they line up from group to group at any width of the window,
// and the last item may use the empty columns after it. A column starts at a third or two thirds of the width; a
// wider item may push it.
+ (NSGridView *)threeColumns:(NSArray<NSView *> *)cells
{
    NSGridView *grid=[self grid:cells columns:3 spacing:20];
    NSInteger last=(NSInteger)cells.count-1;
    if(last>=0 && last%3<2)[grid mergeCellsInHorizontalRange:NSMakeRange(last%3,3-last%3) verticalRange:NSMakeRange(last/3,1)];
    [grid.widthAnchor constraintGreaterThanOrEqualToConstant:3*196+2*grid.columnSpacing].active=YES;
    for(NSInteger c=1;c<3;c++){
        NSView *first=nil;
        for(NSInteger r=0;r<grid.numberOfRows && first==nil;r++){
            NSGridCell *cell=[grid cellAtColumnIndex:c rowIndex:r];
            if(cell.contentView.superview && [grid cellAtColumnIndex:c-1 rowIndex:r]!=cell)first=cell.contentView;
        }
        if(first==nil)continue;
        NSLayoutGuide *start=[NSLayoutGuide new];start.identifier=TSEvenColumnsGuide;[grid addLayoutGuide:start];
        NSLayoutConstraint *place=[first.leadingAnchor constraintEqualToAnchor:start.trailingAnchor];place.priority=NSLayoutPriorityDefaultHigh+1;
        [NSLayoutConstraint activateConstraints:@[[start.leadingAnchor constraintEqualToAnchor:grid.leadingAnchor],
            [start.widthAnchor constraintEqualToAnchor:grid.widthAnchor multiplier:c/3.0 constant:grid.columnSpacing*c/3.0],place]];
    }
    return grid;
}
+ (NSView *)buildRow:(NSDictionary *)model views:(NSMutableDictionary<NSString *,NSView *> *)views text:(NSString *(^)(NSString *))text
{
    NSString *kind=model[@"kind"],*title=text(model[@"title"]),*note=text(model[@"note"]);
    NSUInteger indent=[model[@"indent"] unsignedIntegerValue];
    NSMutableArray<NSView *> *controls=[NSMutableArray array];
    for(NSString *key in model[@"controls"]){NSView *control=[self take:key from:views];[self prepare:control];[controls addObject:control];}
    NSView *accessory=nil,*row=nil;
    if([kind isEqual:@"switch"] || [kind isEqual:@"switchpopup"]){
        NSButton *source=(NSButton *)controls.firstObject;source.title=title;
        NSView *toggle=[TSPrefPaneLayout switchForButton:source];
        if([kind isEqual:@"switchpopup"])[TSCatalogGroupPopups addObject:controls[1]];
        accessory=[kind isEqual:@"switchpopup"]?[self horizontal:@[controls[1],toggle] spacing:12]:toggle;
    }else if([kind isEqual:@"popup"]){
        BOOL pair=[controls.firstObject.identifier isEqual:@"settings.G6V-Sw-jFT"] || [controls.firstObject.identifier isEqual:@"settings.iRm-g2-CpD"];
        NSView *choice=[TSPrefPaneLayout choiceForControls:pair?controls:@[TSCatalogRequired(controls.firstObject)]];
        choice.accessibilityLabel=title;
        if(!pair && controls.count>1){((NSButton *)controls[1]).title=text(model[@"button"]);accessory=[self horizontal:@[choice,controls[1]] spacing:8];}else accessory=choice;
    }else if([kind isEqual:@"text"] || [kind isEqual:@"integer"] || [kind isEqual:@"path"]){
        NSTextField *field=(NSTextField *)controls.firstObject;field.accessibilityLabel=title;
        if(![kind isEqual:@"path"]){field.alignment=NSTextAlignmentRight;[field.widthAnchor constraintEqualToConstant:64].active=YES;}
        else{field.lineBreakMode=NSLineBreakByTruncatingMiddle;[field.widthAnchor constraintGreaterThanOrEqualToConstant:150].active=YES;}
        NSMutableArray *parts=[NSMutableArray arrayWithObject:field];
        if([kind isEqual:@"integer"])[parts addObject:[TSPrefPaneLayout stepperForIntegerField:field]];
        if([model[@"unit"] length])[parts addObject:[self label:text(model[@"unit"]) small:YES]];
        if(controls.count>1){((NSButton *)controls[1]).title=text(model[@"button"]);[parts addObject:controls[1]];}
        accessory=parts.count==1?field:[self horizontal:parts spacing:8];
        // 4 points keep the field's focus ring off its stepper.
        if([kind isEqual:@"integer"])[(NSStackView *)accessory setCustomSpacing:4 afterView:field];
    }else if([kind isEqual:@"font"]){
        controls.firstObject.accessibilityIdentifier=@"settings.user-data";
        NSTextField *name=(NSTextField *)controls.firstObject;name.textColor=NSColor.secondaryLabelColor;
        // A long font name is shortened at its end, and shown whole on hover, so that the row's title keeps its room.
        name.lineBreakMode=NSLineBreakByTruncatingTail;name.allowsExpansionToolTips=YES;
        [name.widthAnchor constraintLessThanOrEqualToConstant:240].active=YES;
        [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh-10 forOrientation:NSLayoutConstraintOrientationHorizontal];
        accessory=[self horizontal:controls spacing:8];
    }else if([kind isEqual:@"button"] || [kind isEqual:@"link"] || [kind isEqual:@"radio"]){
        NSButton *button=(NSButton *)controls.firstObject;button.title=title;
        if([kind isEqual:@"radio"]){
            // A check cell from a nib retains its checkbox bezel when only its
            // type changes. Replace the cell, retaining the typed outlet itself.
            NSButton *radio=[NSButton radioButtonWithTitle:title target:button.target action:button.action];
            radio.state=button.state;radio.tag=button.tag;radio.enabled=button.enabled;
            button.cell=radio.cell;
        }
        if([kind isEqual:@"link"]){button.bordered=NO;button.attributedTitle=[[NSAttributedString alloc]initWithString:title attributes:@{NSForegroundColorAttributeName:NSColor.linkColor,NSFontAttributeName:[NSFont systemFontOfSize:NSFont.systemFontSize]}];}
        NSView *content=button;
        if(note.length || [kind isEqual:@"radio"]){
            NSStackView *stack=[TSPrefPaneLayout stackWithViews:@[button] orientation:NSUserInterfaceLayoutOrientationVertical];
            stack.identifier=@"label.catalog-stack";stack.spacing=2;
            if(note.length)[stack addArrangedSubview:[self label:note small:YES]];
            for(NSView *child in stack.arrangedSubviews)[child.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active=YES;
            content=stack;
        }
        // A second control is the row's own button, named by the row's button key.
        if(controls.count>1){
            NSButton *action=(NSButton *)controls[1];action.title=text(TSCatalogRequired(model[@"button"]));
            row=[TSPrefPaneLayout catalogContent:content button:action line:button indent:indent];
        }else row=[TSPrefPaneLayout catalogContent:content trailing:[kind isEqual:@"button"] && !indent indent:indent];
    }else if([kind isEqual:@"status"]){
        // A status line on the left and its action on the right, outside a group card.
        NSTextField *status=(NSTextField *)controls.firstObject;NSButton *action=(NSButton *)controls[1];action.title=title;
        status.font=[NSFont systemFontOfSize:NSFont.smallSystemFontSize];status.textColor=NSColor.secondaryLabelColor;
        status.lineBreakMode=NSLineBreakByTruncatingTail;
        status.accessibilityIdentifier=@"settings.user-data"; // A date that changes at run time, not a setting name.
        [status setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [status setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [action setContentCompressionResistancePriority:751 forOrientation:NSLayoutConstraintOrientationHorizontal];
        row=[NSView new];row.translatesAutoresizingMaskIntoConstraints=NO;
        [row addSubview:status];[row addSubview:action];
        [NSLayoutConstraint activateConstraints:@[
            [status.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:12],
            [status.firstBaselineAnchor constraintEqualToAnchor:action.firstBaselineAnchor],
            [action.leadingAnchor constraintGreaterThanOrEqualToAnchor:status.trailingAnchor constant:12],
            [action.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
            [action.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [action.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor],
            [action.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor],
            [row.heightAnchor constraintGreaterThanOrEqualToConstant:38]]];
        NSLayoutConstraint *fit=[row.heightAnchor constraintEqualToConstant:38];fit.priority=249;fit.active=YES;
    }else if([kind isEqual:@"keybindings"] || [kind isEqual:@"droppedfiles"]){
        NSView *list=controls.firstObject;list.accessibilityLabel=title;
        NSView *body=TSCatalogRequired(list.subviews.firstObject);
        [NSLayoutConstraint activateConstraints:@[[body.leadingAnchor constraintEqualToAnchor:list.leadingAnchor],[body.trailingAnchor constraintEqualToAnchor:list.trailingAnchor],[body.topAnchor constraintEqualToAnchor:list.topAnchor],[body.bottomAnchor constraintEqualToAnchor:list.bottomAnchor]]];
        row=[TSPrefPaneLayout catalogContent:list trailing:NO indent:indent];
        [list.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12].active=YES;
    }else if([kind isEqual:@"themelist"]){
        // The frame of the list and its bar, fitted again to the list's outer view (take: removed its constraints).
        NSView *list=controls.firstObject,*frame=TSCatalogRequired(list.subviews.firstObject);
        [NSLayoutConstraint activateConstraints:@[[frame.leadingAnchor constraintEqualToAnchor:list.leadingAnchor],[frame.trailingAnchor constraintEqualToAnchor:list.trailingAnchor],[frame.topAnchor constraintEqualToAnchor:list.topAnchor],[frame.bottomAnchor constraintEqualToAnchor:list.bottomAnchor]]];
        row=[TSPrefPaneLayout catalogContent:list trailing:NO indent:indent];
        [list.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12].active=YES;
    }else if([kind isEqual:@"latexpanel"]){
        // The whole pane of LaTeX Panel, fitted again to its outer view (take: removed its constraints).
        NSView *outer=controls.firstObject,*pane=TSCatalogRequired(outer.subviews.firstObject);
        [NSLayoutConstraint activateConstraints:@[[pane.leadingAnchor constraintEqualToAnchor:outer.leadingAnchor],[pane.trailingAnchor constraintEqualToAnchor:outer.trailingAnchor],[pane.topAnchor constraintEqualToAnchor:outer.topAnchor],[pane.bottomAnchor constraintEqualToAnchor:outer.bottomAnchor]]];
        row=[TSPrefPaneLayout catalogContent:outer trailing:NO indent:indent];
        [outer.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12].active=YES;
    }else if([kind isEqual:@"description"]){row=[TSPrefPaneLayout catalogContent:[self label:title small:YES] trailing:NO indent:indent];
    }else if([kind isEqual:@"buttons"] || [kind isEqual:@"checks"] || [kind isEqual:@"checkgrid"]){
        for(NSUInteger i=0;i<controls.count;i++)((NSButton *)controls[i]).title=text(model[@"choices"][i]);
        NSView *body=[kind isEqual:@"checkgrid"]?[self threeColumns:controls]:[self horizontal:controls spacing:[kind isEqual:@"checks"]?14:8];
        if([kind isEqual:@"checks"])accessory=body;else row=[TSPrefPaneLayout catalogContent:body trailing:[kind isEqual:@"buttons"] indent:indent];
    }else if([kind isEqual:@"color"]){accessory=controls.firstObject;
    }else if([kind isEqual:@"colors"] || [kind isEqual:@"colortable"]){
        NSMutableArray *cells=[NSMutableArray array];
        BOOL table=[kind isEqual:@"colortable"];
        if(table){
            [cells addObject:NSGridCell.emptyContentView];
            for(NSString *column in model[@"columns"]){
                NSTextField *header=[self label:text(column) small:YES];
                header.maximumNumberOfLines=1;header.lineBreakMode=NSLineBreakByClipping;
                CGFloat width=ceil([header.stringValue sizeWithAttributes:@{NSFontAttributeName:TSCatalogRequired(header.font)}].width)+4;
                [header.widthAnchor constraintGreaterThanOrEqualToConstant:width].active=YES;
                [cells addObject:header];
            }
        }
        for(NSDictionary *item in model[@"items"]){
            // A row of headings above an item names what its colors are for, column by column.
            if(table && [item[@"headings"] count]){
                [cells addObject:NSGridCell.emptyContentView];
                for(NSString *key in item[@"headings"]){
                    if(!key.length){[cells addObject:NSGridCell.emptyContentView];continue;}
                    NSTextField *heading=[self label:text(key) small:YES];
                    heading.identifier=[@"heading." stringByAppendingString:key];
                    heading.maximumNumberOfLines=1;heading.lineBreakMode=NSLineBreakByClipping;
                    CGFloat width=ceil([heading.stringValue sizeWithAttributes:@{NSFontAttributeName:TSCatalogRequired(heading.font)}].width)+4;
                    [heading.widthAnchor constraintGreaterThanOrEqualToConstant:width].active=YES;
                    [cells addObject:heading];
                }
            }
            NSTextField *label=[self label:text(item[@"title"]) small:NO];
            NSMutableArray *wells=[NSMutableArray array];
            for(NSString *key in item[@"controls"]){NSView *well=[self take:key from:views];[self prepare:well];well.accessibilityLabel=label.stringValue;
                SEL action=[well isKindOfClass:NSColorWell.class]?[(NSColorWell *)well action]:NULL;
                if(action==@selector(SourceAlphaChanged:) || action==@selector(ConsoleAlphaChanged:) || action==@selector(PreviewAlphaChanged:))well=[TSPrefPaneLayout opacityForColorWell:(NSColorWell *)well];
                [wells addObject:well];}
            if(table){[cells addObject:label];NSUInteger i=0;for(NSNumber *occupied in item[@"occupied"])[cells addObject:occupied.boolValue?wells[i++]:NSGridCell.emptyContentView];}
            else if(item[@"switch"]){
                // A color that may give way to the system's: its switch under the well, at the left edge of the column.
                // The cell is a group named after the color, so that the switches, which have the same title, are told apart.
                NSButton *box=(NSButton *)[self take:TSCatalogRequired(item[@"switch"]) from:views];[self prepare:box];
                box.controlSize=NSControlSizeSmall;box.font=[NSFont systemFontOfSize:NSFont.smallSystemFontSize];
                box.title=text(item[@"switchTitle"]);
                NSStackView *cell=[TSPrefPaneLayout stackWithViews:@[[self horizontal:@[TSCatalogRequired(wells.firstObject),label] spacing:8],box] orientation:NSUserInterfaceLayoutOrientationVertical];
                cell.alignment=NSLayoutAttributeLeading;cell.spacing=4;
                // The name and the switch keep their whole width: the narrower of the two must not set the cell's.
                for(NSView *part in @[label,box])[part setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
                cell.identifier=[@"cell." stringByAppendingString:TSCatalogRequired(item[@"switch"])];
                cell.accessibilityElement=YES;cell.accessibilityRole=NSAccessibilityGroupRole;cell.accessibilityLabel=label.stringValue;
                [cells addObject:cell];
            }
            else [cells addObject:[self horizontal:@[TSCatalogRequired(wells.firstObject),label] spacing:8]];
        }
        NSGridView *grid=table?[self grid:cells columns:4 spacing:28]:[self threeColumns:cells];
        if(table){grid.identifier=@"settings.color-table";grid.rowSpacing=8;grid.rowAlignment=NSGridRowAlignmentNone;[grid columnAtIndex:0].width=110;for(NSInteger c=1;c<4;c++)[grid columnAtIndex:c].xPlacement=NSGridCellPlacementCenter;for(NSInteger r=0;r<grid.numberOfRows;r++)[grid rowAtIndex:r].yPlacement=NSGridCellPlacementCenter;}
        row=[TSPrefPaneLayout catalogContent:grid trailing:NO indent:indent];
    }
    if(!row && accessory)row=[TSPrefPaneLayout catalogRowWithTitle:title note:note accessory:accessory expands:[kind isEqual:@"path"] indent:indent];
    if(row && controls.count && [controls.firstObject isKindOfClass:NSControl.class] && ![kind isEqual:@"status"]) {
        NSMutableArray<NSView *> *labels=[NSMutableArray arrayWithArray:row.subviews];
        while(labels.count){NSView *candidate=labels.lastObject;[labels removeLastObject];
            if([candidate isKindOfClass:NSTextField.class] && !((NSTextField *)candidate).editable && ([candidate.identifier isEqual:@"label.catalog-row"] || [candidate.identifier isEqual:@"note.catalog-row"]))
                [candidate bind:NSEnabledBinding toObject:TSCatalogRequired(controls.firstObject) withKeyPath:@"enabled" options:nil];
            [labels addObjectsFromArray:candidate.subviews];
        }
    }
    // The title of a font row keeps the width of its longest word, wrapping if need be; the font name gives way first.
    if(row && [kind isEqual:@"font"]){
        NSTextField *label=nil;NSMutableArray<NSView *> *pending=[NSMutableArray arrayWithObject:row];
        while(pending.count && label==nil){NSView *v=pending.lastObject;[pending removeLastObject];if([v.identifier isEqual:@"label.catalog-row"])label=(NSTextField *)v;else [pending addObjectsFromArray:v.subviews];}
        CGFloat word=0;for(NSString *part in [label.stringValue componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" -"]])word=MAX(word,ceil([part sizeWithAttributes:@{NSFontAttributeName:TSCatalogRequired(label.font)}].width));
        if(label)[label.widthAnchor constraintGreaterThanOrEqualToConstant:word+4].active=YES;
    }
    // An info button follows the end of the row's name.
    if(row && model[@"info"]){
        NSButton *info=(NSButton *)[self take:model[@"info"] from:views];info.translatesAutoresizingMaskIntoConstraints=NO;
        info.accessibilityLabel=text(model[@"infoLabel"]);info.toolTip=info.accessibilityLabel;
        NSTextField *name=nil;NSMutableArray<NSView *> *pending=[NSMutableArray arrayWithObject:row];
        while(pending.count && name==nil){NSView *v=pending.lastObject;[pending removeLastObject];if([v.identifier isEqual:@"label.catalog-row"])name=(NSTextField *)v;else [pending addObjectsFromArray:v.subviews];}
        TSCatalogRequired(name);[row addSubview:info];
        CGFloat width=ceil([name.attributedStringValue size].width)+4;
        [NSLayoutConstraint activateConstraints:@[[info.leadingAnchor constraintEqualToAnchor:name.leadingAnchor constant:width+4],
            [info.centerYAnchor constraintEqualToAnchor:name.firstBaselineAnchor constant:-ceil(name.font.capHeight/2)],
            [info.widthAnchor constraintEqualToConstant:16],[info.heightAnchor constraintEqualToConstant:16]]];
    }
    if(row)row.identifier=[@"row." stringByAppendingString:TSCatalogRequired(model[@"id"])];
    return row;
}
+ (NSDictionary<TSSettingsCategoryID,NSViewController *> *)compose:(NSArray<TSPrefPaneController *> *)panes preferences:(TSPreferences *)preferences
{
    NSMutableDictionary *views=[NSMutableDictionary dictionary];NSBundle *bundle=NSBundle.mainBundle;
    for(TSPrefPaneController *pane in panes){[self collect:pane.view into:views];if(pane.nibBundle)bundle=pane.nibBundle;}
    NSString *(^text)(NSString *)=^NSString *(NSString *key){return key.length?[bundle localizedStringForKey:key value:key table:@"SettingsCategories"]:@"";};
    [self splitMatrix:(NSMatrix *)[self take:@"settings.621" from:views] identifiers:@[@"settings.cell.cgA-o7-Bdw",@"settings.cell.f1k-jx-ley",@"settings.cell.840",@"settings.cell.841",@"settings.cell.842",@"settings.cell.843",@"settings.cell.844",@"settings.cell.845",@"settings.cell.846",@"settings.cell.XoX-gZ-pO3",@"settings.cell.PhR-Vr-jce",@"settings.cell.CPb-hk-Gqb"] into:views];
    [self splitMatrix:(NSMatrix *)[self take:@"settings.cp7-bc-avh" from:views] identifiers:@[@"settings.cell.teg-0p-Q8J",@"settings.cell.3eF-XA-ahc",@"settings.cell.8Wq-gx-FqO"] into:views];
    NSButton *legacy=[NSButton radioButtonWithTitle:@"" target:preferences action:@selector(legacySpellCheckPressed:)];legacy.identifier=@"settings.legacy-spelling";preferences.legacySpellCheckButton=legacy;views[@"settings.legacy-spelling"]=legacy;
    NSArray *newIDs=@[@"settings.edit-completion",@"settings.hidden-settings-help"];
    SEL actions[]={@selector(openCommandCompletionList:),@selector(displayCommentLines:)};
    for(NSUInteger i=0;i<newIDs.count;i++){NSButton *b=[NSButton buttonWithTitle:@"" target:i==0?nil:preferences action:actions[i]];b.identifier=newIDs[i];views[newIDs[i]]=b;}
    NSButton *markKeys=[NSButton checkboxWithTitle:@"" target:preferences action:@selector(completionMarkKeysPressed:)];markKeys.identifier=@"settings.completion-mark-keys";preferences.completionMarkKeysButton=markKeys;views[@"settings.completion-mark-keys"]=markKeys;
    // Choosing a profile asks at once whether to apply it.
    NSPopUpButton *engineProfile=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];engineProfile.identifier=@"settings.engine-profile";engineProfile.target=preferences;engineProfile.action=@selector(applyEngineProfile:);preferences.engineProfilePopup=engineProfile;views[@"settings.engine-profile"]=engineProfile;
    NSPopUpButton *defaultEngine=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];defaultEngine.identifier=@"settings.default-engine";defaultEngine.target=preferences;defaultEngine.action=@selector(defaultEngineChosen:);defaultEngine.menu.delegate=preferences;preferences.defaultEnginePopup=defaultEngine;views[@"settings.default-engine"]=defaultEngine;
    // The index and MetaPost commands of the Related Tools group.
    NSArray *commandIDs=@[@"settings.makeindex-command",@"settings.metapost-command"];
    SEL commandActions[]={@selector(makeIndexEngineChanged:),@selector(metaPostEngineChanged:)};
    for(NSUInteger i=0;i<commandIDs.count;i++){
        NSTextField *field=[NSTextField textFieldWithString:@""];field.identifier=commandIDs[i];field.target=preferences;field.action=commandActions[i];
        field.cell.scrollable=YES;field.cell.sendsActionOnEndEditing=YES;
        if(i==0)preferences.makeIndexEngineField=field;else preferences.metaPostEngineField=field;
        views[commandIDs[i]]=field;
    }
    NSButton *editEngines=[NSButton buttonWithTitle:@"" target:preferences action:@selector(openEnginesFolder:)];editEngines.identifier=@"settings.default-engine-edit";preferences.editEnginesButton=editEngines;views[@"settings.default-engine-edit"]=editEngines;
    // Alternate Engine: the programs and engine files, Edit Engine List, and an info button beside its name.
    NSPopUpButton *alternateEngine=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];alternateEngine.identifier=@"settings.alternate-engine";alternateEngine.target=preferences;alternateEngine.action=@selector(alternateEngineChosen:);alternateEngine.menu.delegate=preferences;preferences.alternateEnginePopup=alternateEngine;views[@"settings.alternate-engine"]=alternateEngine;
    NSButton *editAlternate=[NSButton buttonWithTitle:@"" target:preferences action:@selector(openEnginesFolder:)];editAlternate.identifier=@"settings.alternate-engine-edit";preferences.editAlternateEnginesButton=editAlternate;views[@"settings.alternate-engine-edit"]=editAlternate;
    NSImage *infoImage=[NSImage imageWithSystemSymbolName:@"info.circle" accessibilityDescription:nil]?:[[NSImage alloc]initWithSize:NSMakeSize(16,16)];
    NSButton *alternateInfo=[NSButton buttonWithImage:infoImage target:preferences action:@selector(showAlternateEngineInfo:)];alternateInfo.identifier=@"settings.alternate-engine-info";alternateInfo.title=@"";alternateInfo.imagePosition=NSImageOnly;alternateInfo.bordered=NO;alternateInfo.contentTintColor=NSColor.secondaryLabelColor;preferences.alternateEngineInfoButton=alternateInfo;views[@"settings.alternate-engine-info"]=alternateInfo;
    // Typeset New Documents With: an info button beside its name about the line that names the engine of a document.
    NSButton *programLineInfo=[NSButton buttonWithImage:infoImage target:preferences action:@selector(showProgramLineInfo:)];programLineInfo.identifier=@"settings.program-line-info";programLineInfo.title=@"";programLineInfo.imagePosition=NSImageOnly;programLineInfo.bordered=NO;programLineInfo.contentTintColor=NSColor.secondaryLabelColor;preferences.programLineInfoButton=programLineInfo;views[@"settings.program-line-info"]=programLineInfo;
    // When Nothing Else Is Open; the menu is filled by -refreshGeneralSettingsFromDefaults:.
    NSPopUpButton *nothingOpen=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];nothingOpen.identifier=@"settings.nothing-open";nothingOpen.target=preferences;nothingOpen.action=@selector(nothingOpenChosen:);preferences.nothingOpenPopup=nothingOpen;views[@"settings.nothing-open"]=nothingOpen;
    // Windows When Quitting; the menu is filled by -refreshQuitWindows, also when TeXShop becomes active again after
    // System Settings.
    NSPopUpButton *quitWindows=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];quitWindows.identifier=@"settings.quit-windows";quitWindows.target=preferences;quitWindows.action=@selector(quitWindowsChosen:);quitWindows.menu.delegate=preferences;preferences.quitWindowsPopup=quitWindows;views[@"settings.quit-windows"]=quitWindows;
    // When a Document Opens in General and Preview (Issue #117); the menu is filled by -refreshPreviewSettingsFromDefaults:.
    NSButton *fullPathTitles=[NSButton checkboxWithTitle:@"" target:preferences action:@selector(fullPathTitlesChanged:)];fullPathTitles.identifier=@"settings.full-path-titles";preferences.fullPathTitlesButton=fullPathTitles;views[@"settings.full-path-titles"]=fullPathTitles;
    // ⌘← stops after the indent first in Typing of Editor.
    NSPopUpButton *lineStartMove=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];lineStartMove.identifier=@"settings.line-start-move";lineStartMove.target=preferences;lineStartMove.action=@selector(lineStartMoveChosen:);preferences.lineStartMovePopup=lineStartMove;views[@"settings.line-start-move"]=lineStartMove;
    // Console › Actions: Abort and Trash Aux Files as one button.
    NSButton *consoleAbortTrash=[NSButton checkboxWithTitle:@"" target:preferences action:@selector(consoleAbortTrashChanged:)];consoleAbortTrash.identifier=@"settings.console-abort-trash";preferences.consoleAbortTrashButton=consoleAbortTrash;views[@"settings.console-abort-trash"]=consoleAbortTrash;
    NSPopUpButton *previewAppearance=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];previewAppearance.identifier=@"settings.preview-appearance";previewAppearance.target=preferences;previewAppearance.action=@selector(previewAppearanceChosen:);preferences.previewAppearancePopup=previewAppearance;views[@"settings.preview-appearance"]=previewAppearance;
    NSButton *detectedLinks=[NSButton checkboxWithTitle:@"" target:preferences action:@selector(detectedLinksChanged:)];detectedLinks.identifier=@"settings.preview-detected-links";preferences.detectedLinksButton=detectedLinks;views[@"settings.preview-detected-links"]=detectedLinks;
    NSButton *drawerAtScreenEdge=[NSButton checkboxWithTitle:@"" target:preferences action:@selector(drawerAtScreenEdgeChanged:)];drawerAtScreenEdge.identifier=@"settings.preview-drawer-at-screen-edge";preferences.drawerAtScreenEdgeButton=drawerAtScreenEdge;views[@"settings.preview-drawer-at-screen-edge"]=drawerAtScreenEdge;
    // The font of notes in Preview, and their colors beside those of the source in the themes (Issue #123).
    NSTextField *noteFont=[NSTextField labelWithString:@""];noteFont.identifier=@"settings.note-font";noteFont.selectable=YES;preferences.noteFontTextField=noteFont;views[@"settings.note-font"]=noteFont;
    NSButton *noteFontDefault=[NSButton buttonWithTitle:NSLocalizedStringFromTable(@"document-font-default-cell.title",@"SettingsSource",nil) target:preferences action:@selector(restoreDefaultNoteFont:)];noteFontDefault.identifier=@"settings.note-font-default";preferences.noteFontDefaultButton=noteFontDefault;views[@"settings.note-font-default"]=noteFontDefault;
    NSButton *noteFontSet=[NSButton buttonWithTitle:NSLocalizedStringFromTable(@"906.title",@"SettingsConsole",nil) target:preferences action:@selector(changeNoteFont:)];noteFontSet.identifier=@"settings.note-font-set";views[@"settings.note-font-set"]=noteFontSet;
    NSColorWell *noteText=[[NSColorWell alloc]initWithFrame:NSMakeRect(0,0,59,24)];noteText.identifier=@"settings.note-text-color";noteText.target=preferences;noteText.action=@selector(noteTextColorChanged:);preferences.noteTextColorWell=noteText;views[@"settings.note-text-color"]=noteText;
    NSColorWell *noteBackground=[[NSColorWell alloc]initWithFrame:NSMakeRect(0,0,59,24)];noteBackground.identifier=@"settings.note-background-color";noteBackground.target=preferences;noteBackground.action=@selector(noteBackgroundColorChanged:);preferences.noteBackgroundColorWell=noteBackground;views[@"settings.note-background-color"]=noteBackground;
    __weak TSPreferences *weakPreferences=preferences;
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){[weakPreferences refreshQuitWindows];[weakPreferences refreshWindowTabs];}];
    NSButton *prerelease=[NSButton checkboxWithTitle:@"" target:preferences action:@selector(sparklePrereleaseUpdates:)];prerelease.identifier=@"settings.sparkle-prerelease";preferences.sparklePrereleaseButton=prerelease;views[@"settings.sparkle-prerelease"]=prerelease;
    NSTextField *lastCheck=[NSTextField labelWithString:@""];lastCheck.identifier=@"settings.sparkle-last-check";preferences.sparkleLastCheckField=lastCheck;views[@"settings.sparkle-last-check"]=lastCheck;
    NSButton *checkNow=[NSButton buttonWithTitle:@"" target:preferences action:@selector(checkForUpdatesFromSettings:)];checkNow.identifier=@"settings.sparkle-check-now";preferences.sparkleCheckNowButton=checkNow;views[@"settings.sparkle-check-now"]=checkNow;
    // The key binding list is edited in place in Keyboard.
    if(preferences.keyBindings==nil)preferences.keyBindings=[TSKeyBindingsController new];
    NSView *bindings=preferences.keyBindings.view;bindings.identifier=@"settings.key-bindings";views[@"settings.key-bindings"]=bindings;
    // What a dropped file inserts is edited in place in Editor, in a list made like the key bindings.
    if(preferences.droppedFiles==nil)preferences.droppedFiles=[[TSDroppedFileListController alloc]initWithDefaults:NSUserDefaults.standardUserDefaults];
    NSView *droppedFiles=preferences.droppedFiles.view;droppedFiles.identifier=@"settings.dropped-files";views[@"settings.dropped-files"]=droppedFiles;
    // Edit Themes: the themes in ~/Library/TeXShop/Themes, beside those that come with TeXShop.
    NSURL *bundledThemes=[NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"TeXShop/Themes" isDirectory:YES];
    preferences.themeList=[[TSSettingsThemeList alloc]initWithStore:[preferences themeStore] bundledDirectory:bundledThemes owner:preferences text:text];
    views[@"settings.theme-list"]=preferences.themeList.view;
    // LaTeX Panel: the buttons of the panel.
    if(preferences.latexPanelPane==nil)
        preferences.latexPanelPane=[[TSLaTeXPanelPaneController alloc]initWithStore:TSLaTeXPanelStore.sharedStore defaults:NSUserDefaults.standardUserDefaults];
    NSView *latexPanel=[NSView new];latexPanel.identifier=@"settings.latexpanel";[latexPanel addSubview:preferences.latexPanelPane.view];views[@"settings.latexpanel"]=latexPanel;
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(NSDictionary *category in TSSettingsCatalogLayout()){
        NSString *cid=category[@"id"];NSMutableArray *groups=[NSMutableArray array];
        for(NSDictionary *model in category[@"groups"]){
            if([model[@"plain"] boolValue]){
                // Rows below the cards, such as an action for the whole category.
                NSView *plain=[NSView new];plain.translatesAutoresizingMaskIntoConstraints=NO;plain.identifier=model[@"id"];
                NSMutableArray *rows=[NSMutableArray array];
                for(NSDictionary *row in model[@"rows"]){NSView *built=[self buildRow:row views:views text:text];if(built)[rows addObject:built];}
                [TSPrefPaneLayout attachRows:rows toView:plain];
                [groups addObject:plain];
                continue;
            }
            TSSettingsGroupView *group=[TSSettingsGroupView new];group.identifier=model[@"id"];group.title=text(model[@"title"]);group.accessibilityLabel=group.title;
            NSTextField *heading=[self label:group.title small:NO];heading.font=[NSFont boldSystemFontOfSize:NSFont.systemFontSize];heading.identifier=[@"heading." stringByAppendingString:TSCatalogRequired(group.identifier)];
            NSMutableArray *rows=[NSMutableArray arrayWithObject:heading];
            TSCatalogGroupPopups=[NSMutableArray array];
            for(NSDictionary *row in model[@"rows"]){NSView *built=[self buildRow:row views:views text:text];if(built)[rows addObject:built];}
            NSView *content=group.contentView;
            [TSPrefPaneLayout attachRows:rows toView:content];
            // The pop-up menus beside switches in one group share one width: that of the
            // widest menu, also when items are added after the pane is built.
            if(TSCatalogGroupPopups.count>1){NSView *first=TSCatalogGroupPopups.firstObject;
                for(NSView *popup in TSCatalogGroupPopups){[popup setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];[popup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
                    if(popup!=first)[popup.widthAnchor constraintEqualToAnchor:first.widthAnchor].active=YES;}}
            TSCatalogGroupPopups=nil;
            [NSLayoutConstraint activateConstraints:@[[content.leadingAnchor constraintEqualToAnchor:group.leadingAnchor],[content.trailingAnchor constraintEqualToAnchor:group.trailingAnchor],[content.topAnchor constraintEqualToAnchor:group.topAnchor],[content.bottomAnchor constraintEqualToAnchor:group.bottomAnchor]]];
            [groups addObject:group];
        }
        NSViewController *controller=[[NSViewController alloc]initWithNibName:nil bundle:nil];controller.title=text(cid);
        controller.view=[[NSView alloc]initWithFrame:NSMakeRect(0,0,700,600)];controller.view.identifier=[@"category." stringByAppendingString:cid];
        [TSPrefPaneLayout attachRows:groups toView:controller.view];[TSPrefPaneLayout decorateGroupsInView:controller.view];
        NSStackView *stack=(NSStackView *)controller.view.subviews.firstObject;stack.spacing=18;stack.edgeInsets=NSEdgeInsetsMake(14,24,24,24);
        for(NSLayoutConstraint *c in stack.constraints.copy)if(c.firstAttribute==NSLayoutAttributeWidth && c.secondItem==stack)c.constant=-48;
        TSSettingsCategory *design=[TSSettingsCategory standardCategoryWithIdentifier:cid];
        NSView *header=[TSPrefPaneLayout categoryHeaderWithTitle:TSCatalogRequired(controller.title) summary:text([cid stringByAppendingString:@".summary"]) symbol:design.symbolName color:design.color];
        [stack insertArrangedSubview:header atIndex:0];[stack setCustomSpacing:8 afterView:header];[header.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-48].active=YES;
        result[cid]=controller;
    }
    [preferences sparkleStatusControlsDidLoad];
    return result;
}
@end
