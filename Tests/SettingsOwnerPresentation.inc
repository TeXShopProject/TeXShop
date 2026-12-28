#import "TSSettingsSidebarRow.h"
#import "TSSettingsCategoryList.h"
@interface NSButtonCell (AuditedButtonType)
- (NSInteger)_buttonType;
@end
static void CountPresentedControls(NSView *view, NSUInteger counts[4]) {
    if (view.hidden || NSWidth(view.frame) < 0.5 || NSHeight(view.frame) < 0.5) return;
    if ([view.identifier hasPrefix:@"row.catalog."]) Check(NSHeight(view.frame)>=38,@"Catalog control rows preserve the 38 point minimum");
    if ([view isKindOfClass:NSSwitch.class]) {
        counts[0]++;
        Check(((NSSwitch *)view).controlSize == NSControlSizeSmall, @"Every displayed on/off switch is small");
    }
    if ([view isKindOfClass:NSButton.class]) {
        NSButtonCell *cell = ((NSButton *)view).cell;
        Check([cell respondsToSelector:@selector(_buttonType)], @"AppKit exposes the cell type used by the visual audit");
        NSInteger type = [cell _buttonType];
        if (type == NSButtonTypeSwitch) counts[1]++;
        if (type == NSButtonTypeRadio) counts[2]++;
    }
    if ([view isKindOfClass:NSMatrix.class]) counts[3]++;
    for (NSView *child in view.subviews) CountPresentedControls(child, counts);
}
static void CheckOwnerPresentation(TSSettingsWindowController *shell) {
    // A fixed wrapping label exercises measurement even in languages whose own
    // category names all fit on one line (notably Japanese).
    for(NSInteger width=158;width<=330;width++){
        NSString *title=@"Documents et enregistrement";
        TSSettingsCategory *category=[TSSettingsCategoryList standardList].categories.firstObject;
        NSTableCellView *cell=[TSSettingsSidebarRow cellForCategory:category title:title];
        CGFloat height=[TSSettingsSidebarRow heightForTitle:title cellWidth:width];
        cell.frame=NSMakeRect(0,0,width,height);[cell layoutSubtreeIfNeeded];
        NSTextField *label=cell.textField;
        NSRect rect=[label frameForAlignmentRect:NSMakeRect(0,0,width-40,1)];
        CGFloat needed=[label.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(rect),CGFLOAT_MAX)].height;
        Check(needed<=NSHeight(label.bounds)+1 && NSHeight(label.bounds)<=height-5,@"Long localized sidebar names fit at every supported width");
    }
    NSSearchField *search=[shell valueForKey:@"settingsSearchField"];
    for(NSInteger sidebarWidth=190;sidebarWidth<=330;sidebarWidth++){
        NSRect textRect=[(NSSearchFieldCell *)search.cell searchTextRectForBounds:NSMakeRect(0,0,sidebarWidth-20,NSHeight(search.bounds))];
        CGFloat needed=[search.placeholderString sizeWithAttributes:@{NSFontAttributeName:search.font}].width;
        Check(needed<=NSWidth(textRect),@"Search placeholder fits every supported sidebar width");
    }

    for(TSSettingsCategory *category in [TSSettingsCategoryList standardList].categories){
        NSString *title=[fixture localizedStringForKey:category.identifier value:nil table:@"SettingsCategories"];
        for(NSInteger columnWidth=158;columnWidth<=330;columnWidth++){
            NSNumber *width=@(columnWidth);
            NSTableCellView *cell=[TSSettingsSidebarRow cellForCategory:category title:title];
            CGFloat height=[TSSettingsSidebarRow heightForTitle:title cellWidth:width.doubleValue];
            cell.frame=NSMakeRect(0,0,width.doubleValue,height);[cell layoutSubtreeIfNeeded];
            NSTextField *label=cell.textField;label.font=[NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular];[cell layoutSubtreeIfNeeded];
            // Measure the constrained table width, not AppKit’s temporary intrinsic cell expansion.
            CGFloat textWidth=width.doubleValue-40;
            CGFloat measuredWidth=NSWidth([label frameForAlignmentRect:NSMakeRect(0,0,textWidth,1)]);
            NSSize natural=[label.cell cellSizeForBounds:NSMakeRect(0,0,measuredWidth,CGFLOAT_MAX)];
            Check(label.maximumNumberOfLines==2 && label.lineBreakMode==NSLineBreakByWordWrapping && natural.height<=NSHeight(label.bounds)+1 && NSHeight(label.bounds)<=height-5,@"Long localized sidebar names fit at every supported width");
            CGFloat single=[title sizeWithAttributes:@{NSFontAttributeName:label.font}].width;
            if([fixture.bundlePath.lastPathComponent isEqual:@"de.bundle"] && [category.identifier isEqual:@"spelling"])Check(single<=textWidth,@"German spelling title fits without splitting its word");
            Check(natural.height>24 || height==30,[NSString stringWithFormat:@"One-line sidebar %@ width=%g label=%g natural=%g height=%g",title,width.doubleValue,textWidth,single,height]);
        }
    }
    NSDictionary *labels=[NSDictionary dictionaryWithContentsOfURL:[fixture URLForResource:@"SettingsCategories" withExtension:@"strings"]];
    Check(labels.count>100,@"Localized labels supply independent search sizing cases");
    for(NSString *text in labels.allValues)for(NSNumber *width in @[@158,@188,@298]){
        CGFloat total=10;
        for(NSNumber *size in @[@(NSFont.systemFontSize),@(NSFont.smallSystemFontSize)]){
            NSTextField *label=[NSTextField wrappingLabelWithString:text];label.font=[NSFont systemFontOfSize:size.doubleValue weight:NSFontWeightRegular];
            NSRect bounds=[label frameForAlignmentRect:NSMakeRect(0,0,width.doubleValue-16,1)];
            total+=ceil([label.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(bounds),CGFLOAT_MAX)].height);
        }
        Check([TSSettingsSidebarRow heightForSearchTitle:text categoryTitle:text cellWidth:width.doubleValue]==MAX(44,total),@"Search result height matches regular display");
    }
    for(NSString *query in @[@"utf",@"自動",@"Dock",[fixture localizedStringForKey:@"appearance" value:nil table:@"SettingsCategories"]]){
        [shell setSettingsSearchQuery:query];
        for(NSNumber *width in @[@158,@188,@298]){
            shell.categoryTable.tableColumns.firstObject.width=width.doubleValue;
            for(NSUInteger i=0;i<shell.searchResults.count;i++){
                NSTableCellView *cell=(NSTableCellView *)[shell tableView:shell.categoryTable viewForTableColumn:shell.categoryTable.tableColumns.firstObject row:i];
                CGFloat height=[shell tableView:shell.categoryTable heightOfRow:i];cell.frame=NSMakeRect(0,0,width.doubleValue,height);cell.textField.font=[NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular];[cell layoutSubtreeIfNeeded];
                NSTextField *category=(NSTextField *)Find(cell,@"search.result.category");
                if (!shell.searchResults[i].targetIdentifier.length) {
                    Check(category==nil && cell.subviews.count==2,@"Category result has one name and its category icon");
                    continue;
                }
                Check(category.stringValue.length>0,@"Search result retains its category label");
                CGFloat requiredTextHeight=0;
                for(NSTextField *label in @[cell.textField,category]){
                    NSRect frame=[label alignmentRectForFrame:label.frame];
                    CGFloat needed=ceil([label.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(label.bounds),CGFLOAT_MAX)].height);
                    requiredTextHeight+=needed;
                    Check(NSMinY(frame)>=0 && NSMaxY(frame)<=height && NSHeight(label.bounds)>=needed,[NSString stringWithFormat:@"Wrapped search result names and categories fit the row: %@ label=%@ frame=%@ bounds=%@ required=%g height=%g",cell.textField.stringValue,label.stringValue,NSStringFromRect(frame),NSStringFromRect(label.bounds),needed,height]);
                }
                Check(fabs(height-MAX(44,requiredTextHeight+4+2+4))<0.01,[NSString stringWithFormat:@"Search result height matches regular display: %@ height=%g need=%g cell=%g requested=%g",cell.textField.stringValue,height,requiredTextHeight+10,NSWidth(cell.bounds),width.doubleValue]);
            }
        }
    }
    [shell setSettingsSearchQuery:@""];
    NSArray *notes=@[@[@"general",@"row.catalog.general.1.0"],@[@"preview",@"row.catalog.preview.4.1"]];
    for(NSArray *entry in notes){NSView *row=Find([shell viewForCategoryIdentifier:entry[0]],entry[1]);Check(Find(row,@"note.catalog-row")!=nil,[NSString stringWithFormat:@"Explanation retained for %@",entry[1]]);}
    // What a document starts with is one group of its own, whose heading says so; its rows need no note of their own.
    NSArray *opening=@[@[@"editor",@"group.editor.9",@[@"0.2",@"0.4",@"0.5",@"5.0",@"6.0"]],@[@"preview",@"group.preview.6",@[@"0.0",@"0.1",@"0.2",@"0.3",@"0.6",@"1.0",@"1.1"]]];
    for(NSArray *entry in opening){
        NSView *pane=[shell viewForCategoryIdentifier:entry[0]],*group=Find(pane,entry[1]);
        Check(group!=nil && [Find(pane,[@"heading." stringByAppendingString:entry[1]]) isKindOfClass:NSTextField.class],[NSString stringWithFormat:@"%@ starts with the group of what a document starts with",entry[0]]);
        for(NSString *number in entry[2]){NSString *identifier=[NSString stringWithFormat:@"row.catalog.%@.%@",entry[0],number];NSView *row=Find(group,identifier);
            Check(row!=nil && Find(row,@"note.catalog-row")==nil,[NSString stringWithFormat:@"%@ is in the group of what a document starts with, without a note",identifier]);}
    }
    for(NSArray *entry in @[@[@"documents",@"row.catalog.documents.1.3"],@[@"typesetting",@"row.catalog.typesetting.9.0"]]){
        NSTextField *note=(NSTextField *)Find(Find([shell viewForCategoryIdentifier:entry[0]],entry[1]),@"note.catalog-row");Check(note.stringValue.length>20,@"Conversion settings include the approved explanation in each language");
    }
    NSTextField *colorMapNote=(NSTextField *)Find(Find([shell viewForCategoryIdentifier:@"preview"],@"row.catalog.preview.4.1"),@"note.catalog-row");
    Check([colorMapNote.stringValue containsString:[fixture localizedStringForKey:@"group.appearance.11.title" value:nil table:@"SettingsCategories"]],@"Color mapping note names the theme group that holds its colors");
    NSDictionary *catalog = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[fixture URLForResource:@"SettingsCatalogReference" withExtension:@"json"]] options:0 error:NULL];
    Check([catalog[@"categories"] count] == 10, @"Independent approved catalog fixture is read");
    NSUInteger expected[4] = {0}, actual[4] = {0};
    for (NSDictionary *category in catalog[@"categories"]) {
        NSString *identifier = category[@"id"];
        Check([shell selectCategoryIdentifier:identifier], @"Catalog category exists");
        Check([shell.window.title isEqual:[fixture localizedStringForKey:identifier value:nil table:@"SettingsCategories"]],@"Every category including Keyboard updates the window title");
        [shell.window.contentView layoutSubtreeIfNeeded];
        NSView *pane = [identifier isEqual:@"keyboard"] ? [[shell valueForKey:@"keyboardPane"] view] : [shell viewForCategoryIdentifier:identifier];
        NSStackView *body = (NSStackView *)pane.subviews.firstObject;
        NSMutableArray<TSSettingsGroupView *> *groups = [NSMutableArray array];
        for (NSView *child in body.arrangedSubviews) if ([child isKindOfClass:TSSettingsGroupView.class]) [groups addObject:(TSSettingsGroupView *)child];
        Check(groups.count == [category[@"groups"] count], @"Catalog and rendered group counts agree");
        for (NSUInteger index = 0; index < groups.count; index++) {
            NSDictionary *reference = category[@"groups"][index];
            TSSettingsGroupView *group = groups[index];
            NSView *card=Find(group,@"card.background");
            Check(card != nil && !card.hidden && !card.hiddenOrHasHiddenAncestor && card.alphaValue>0.99 && NSWidth(card.bounds)>100 && NSHeight(card.bounds)>=38, @"Every catalog group has its visible rounded filled card");
            if ([fixture.bundlePath.lastPathComponent isEqual:@"ja.bundle"])
                Check([group.title isEqual:reference[@"title"]], [NSString stringWithFormat:@"Catalog group order/name %@ #%lu: %@",identifier,(unsigned long)index,group.title]);
            for (NSDictionary *row in reference[@"rows"]) {
                NSString *kind = row[@"kind"];
                if ([kind isEqual:@"switch"] || [kind isEqual:@"switchpopup"]) expected[0]++;
                if ([kind isEqual:@"radio"]) expected[2]++;
                if ([kind isEqual:@"checks"] || [kind isEqual:@"checkgrid"]) expected[1] += [row[@"choices"] count];
                // A color with a system color switch (the cursor and the selection of a theme) has a check box under it.
                if ([kind isEqual:@"colors"]) for (NSDictionary *item in row[@"items"]) if (item[@"switch"]) expected[1]++;
            }
        }
        CountPresentedControls(pane, actual);
    }
    // Save PostScript File, -dALLOWPSTRANSPARENCY and Save related files were removed; the arrow keys switch of
    // Preview, the Advanced Find panel switch and Highlight Fullwidth Letters and Symbols of Editor, and the
    // mark switch of Keyboard, and Keep magnification, display format and split when entering full screen and Show page number in
    // link popups of Preview were added; Syntax Coloring of Editor became a hidden setting; Highlight Index Entries by
    // Default of Editor was added; the system color check boxes of the cursor and the selection of Themes were added;
    // Open Empty Document of General became the When Nothing Else Is Open menu; Show full path in window titles of
    // General was added (Issue #117); Trash aux files when aborting typesetting of Console was added;
    // Turn URLs, phone numbers, etc. in the text into links of Preview was added (Issue #120);
    // the drawer at the edge of the screen of Preview was added (Issue #122).
    Check(expected[0] == 57 && expected[1] == 17 && expected[2] == 2, @"Reference contains fifty-seven switches and two exclusive spelling choices");
    {
        // Updates: Updates to Include above Automatic Checks; the last check and Check for Updates below the cards.
        NSView *updates=[shell viewForCategoryIdentifier:@"updates"];
        NSStackView *updatesBody=(NSStackView *)updates.subviews.firstObject;
        NSMutableArray *order=[NSMutableArray array];for(NSView *child in updatesBody.arrangedSubviews)[order addObject:child.identifier ?: @""];
        Check([order isEqual:@[@"category.header",@"group.updates.1",@"group.updates.0",@"group.updates.2"]],[NSString stringWithFormat:@"Updates order: %@",order]);
        Check([Find(Find(updates,@"group.updates.1"),@"toggle.settings.sparkle-prerelease") isKindOfClass:NSSwitch.class],@"Prereleases are a switch in their own group");
        NSView *footer=Find(updates,@"group.updates.2");
        Check(footer!=nil && ![footer isKindOfClass:TSSettingsGroupView.class] && Find(footer,@"card.background")==nil,@"The check line is outside the cards");
        NSButton *check=(NSButton *)Find(footer,@"settings.sparkle-check-now");NSTextField *last=(NSTextField *)Find(footer,@"settings.sparkle-last-check");
        Check([check.title isEqual:[fixture localizedStringForKey:@"catalog.updates.2.0.title" value:nil table:@"SettingsCategories"]] && check.action==@selector(checkForUpdatesFromSettings:),@"Check for Updates button");
        NSString *lastFormat=[fixture localizedStringForKey:@"catalog.updates.2.0.last" value:nil table:@"SettingsCategories"],*never=[fixture localizedStringForKey:@"catalog.updates.2.0.never" value:nil table:@"SettingsCategories"];
        Check([lastFormat containsString:@"%@"] && [last.stringValue isEqual:[NSString stringWithFormat:lastFormat,never]],[NSString stringWithFormat:@"Without a check the line says so: %@",last.stringValue]);
        Check(NSMaxX([check convertRect:check.bounds toView:updates])>NSMaxX([last convertRect:last.bounds toView:updates]) && NSMinX([last convertRect:last.bounds toView:updates])<NSMinX([check convertRect:check.bounds toView:updates]),@"The last check is on the left and the button on the right");
    }
    // The reference describes checkbox labels as items in its checks/grid rows.
    Check(actual[0] == expected[0] && actual[1] == expected[1] && actual[2] == expected[2] && actual[3] == 0,
          [NSString stringWithFormat:@"Displayed controls: switches=%lu checks=%lu radios=%lu matrices=%lu",(unsigned long)actual[0],(unsigned long)actual[1],(unsigned long)actual[2],(unsigned long)actual[3]]);
    puts("PASS: independent catalog, group cards and actual visible control kinds");
}

static void CollectReviewControls(NSView *view, NSMutableArray *output) {
    if (view.hidden) return;
    if ([view isKindOfClass:NSPopUpButton.class]) {
        [output addObject:@{@"kind":@"choices", @"id":view.identifier ?: @"", @"values":((NSPopUpButton *)view).itemTitles}];
    } else if ([view isKindOfClass:NSButton.class] && ((NSButton *)view).title.length) {
        [output addObject:@{@"kind":@"button", @"id":view.identifier ?: @"", @"value":((NSButton *)view).title}];
    } else if ([view isKindOfClass:NSTextField.class] && !((NSTextField *)view).editable && ((NSTextField *)view).stringValue.length) {
        [output addObject:@{@"kind":@"label", @"id":view.identifier ?: @"", @"value":((NSTextField *)view).stringValue}];
    }
    for (NSView *child in view.subviews) CollectReviewControls(child,output);
}
static void CollectReviewRows(NSView *view, NSMutableArray *output) {
    if ([view.identifier hasPrefix:@"row.catalog."] || [view.identifier isEqual:@"DockIconChoices"]) {
        NSMutableArray *controls=[NSMutableArray array];CollectReviewControls(view,controls);
        [output addObject:@{@"id":view.identifier,@"controls":controls}];return;
    }
    for(NSView *child in view.subviews)CollectReviewRows(child,output);
}
static void WriteWordingReview(TSSettingsWindowController *shell, NSString *folder) {
    NSString *originalCategory=shell.history.currentIdentifier;
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(NSString *category in shell.categoryIdentifiers){[shell selectCategoryIdentifier:category];NSMutableArray *rows=[NSMutableArray array];CollectReviewRows([shell viewForCategoryIdentifier:category],rows);result[category]=rows;}
    [shell selectCategoryIdentifier:originalCategory];
    [[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:NULL] writeToFile:[folder stringByAppendingPathComponent:@"wording-review.json"] atomically:YES];
}
