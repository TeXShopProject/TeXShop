// SPDX-License-Identifier: GPL-2.0-or-later
// Multiple replacement: the library of sets, applying a set, the rule table, the window and the Find menu's items,
// the window's layout in every language and its images. Built by Tests/run-multiple-replace.py; nothing is shown and
// the defaults stay in memory.
#import "TestAppKitIsolation.h"
#import "AdvancedFindTaskWait.h"
#import "TSAdvancedFindController+MultipleReplace.h"
#import "TSMultipleReplaceMenu.h"
#import "TSAdvancedFindTextView.h"
#import "TSAdvancedFindHighlights.h"
#import "TSMultipleReplaceWindowController.h"
#import "TSAdvancedFindHighlights.h"
#import "TSAdvancedFindOptionsForm.h"
#import "TSListBottomBar.h"

static int failures;

static void Check(BOOL ok, NSString *name)
{
    if (!ok) {
        printf("FAIL %s\n", name.UTF8String);
        failures++;
    }
}

static TSAdvancedFindController *MakeController(NSUInteger *beeps)
{
    TSAdvancedFindSettings *settings = [[TSAdvancedFindSettings alloc] initWithDefaults:[TSMemoryDefaults new] findPasteboard:[NSPasteboard pasteboardWithUniqueName]];
    TSAdvancedFindController *controller = [[TSAdvancedFindController alloc] initWithSettings:settings];
    controller.beepHandler = ^{ if (beeps) (*beeps)++; };
    controller.lineEndingHandler = ^NSString *(NSTextView *view) { return @"\n"; };
    return controller;
}

static TSRegexReplacementRule *Rule(NSString *find, NSString *replace, BOOL regex, BOOL enabled)
{
    return [[TSRegexReplacementRule alloc] initWithFindString:find replaceString:replace usesRegularExpression:regex ignoresCase:NO enabled:enabled note:nil];
}

static TSRegexMultipleReplace *Set(NSArray<TSRegexReplacementRule *> *rules)
{
    return [[TSRegexMultipleReplace alloc] initWithRules:rules textualOptions:TSRegexMultipleReplace.defaultTextualOptions
                                regularExpressionOptions:TSRegexMultipleReplace.defaultRegularExpressionOptions replacementSyntax:TSRegexReplacementSyntaxICU];
}

static NSURL *TemporaryLibraryDirectory(void)
{
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    return [directory URLByAppendingPathComponent:@"MultipleReplace" isDirectory:YES];
}

static NSTextView *MakeView(NSString *text)
{
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 80)];
    view.allowsUndo = YES;
    view.richText = NO;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    window.contentView = view;
    [window makeFirstResponder:view];
    view.string = text;
    return view;
}

/// One user action is one undo group, as in the application.
static TSRegexMultipleReplaceResult *Apply(TSAdvancedFindController *controller, TSRegexMultipleReplace *set, NSTextView *view, BOOL inSelection)
{
    NSUndoManager *undo = view.undoManager;
    undo.groupsByEvent = NO;
    [undo beginUndoGrouping];
    __block TSRegexMultipleReplaceResult *result = nil;
    [controller applyMultipleReplace:set inTextView:view inSelection:inSelection completion:^(TSRegexMultipleReplaceResult *done, NSError *error) { result = done; }];
    TSTestWaitForTask(controller, 60);
    [undo endUndoGrouping];
    return result;
}

static void TestLibrary(NSURL *directory)
{
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:directory];
    library.usesTrash = NO;
    Check(library.setNames.count == 0 && ![NSFileManager.defaultManager fileExistsAtPath:directory.path], @"no folder and no set at first; nothing is written");
    Check([TSMultipleReplaceLibrary.fileExtension isEqualToString:@"json"], @"sets are CotEditor replacement definitions in .json files");
    // A set reads back the same: rules, both kinds of options and the replacement syntax.
    TSRegexReplacementRule *noted = [[TSRegexReplacementRule alloc] initWithFindString:@"(\\w+)\t¥" replaceString:@"\\1\n" usesRegularExpression:YES
                                                                             ignoresCase:YES enabled:NO note:@"メモ"];
    TSRegexMultipleReplace *full = [[TSRegexMultipleReplace alloc] initWithRules:@[noted, Rule(@"a", @"b", NO, YES)]
        textualOptions:TSRegexMultipleReplace.defaultTextualOptions | TSRegexFindWholeWord
        regularExpressionOptions:TSRegexMultipleReplace.defaultRegularExpressionOptions | TSRegexFindDotMatchesLineSeparators
        replacementSyntax:TSRegexReplacementSyntaxOgreKit];
    Check([library saveSet:full named:@"Round trip" error:NULL], @"save a set");
    TSRegexMultipleReplace *loaded = [library setNamed:@"Round trip" error:NULL];
    Check([loaded.rules isEqualToArray:full.rules] && loaded.textualOptions == full.textualOptions
          && loaded.regularExpressionOptions == full.regularExpressionOptions && loaded.replacementSyntax == TSRegexReplacementSyntaxOgreKit,
          @"a saved set reads back the same: rules, options and replacement syntax");
    Check([[NSFileManager.defaultManager contentsOfDirectoryAtPath:directory.path error:NULL] isEqualToArray:@[@"Round trip.json"]], @"one file per set, named after the set");
    Check([library removeSetNamed:@"Round trip" error:NULL] && library.setNames.count == 0, @"remove a set");
    // A broken file in the folder: listed, but reading it gives an error instead of a set.
    [@"{ not json" writeToURL:[directory URLByAppendingPathComponent:@"Broken.json"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [full.JSONData writeToURL:[directory URLByAppendingPathComponent:@"CotEditor.cotrpl"] atomically:YES];
    [@"ignored" writeToURL:[directory URLByAppendingPathComponent:@"notes.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSError *brokenError = nil;
    Check([library.setNames isEqualToArray:@[@"Broken"]] && ![library setNamed:@"Broken" error:&brokenError] && brokenError, @"a broken set is listed and reports an error; other files, a .cotrpl among them, are not sets of the folder");
    [NSFileManager.defaultManager removeItemAtURL:[directory URLByAppendingPathComponent:@"CotEditor.cotrpl"] error:NULL];
    [library removeSetNamed:@"Broken" error:NULL];

    TSRegexMultipleReplace *set = Set(@[Rule(@"a", @"b", NO, YES)]);
    // Foundation writes the file name decomposed; the set is listed under the name it was saved with.
    for (NSString *accented in @[@"Caract\u00e8res", @"\uc720\ub2c8\ucf54\ub4dc"]) {
        Check([library saveSet:set named:accented error:NULL] && [library.setNames containsObject:accented] && [library setNamed:accented error:NULL],
              [@"a set is listed under its composed name: " stringByAppendingString:accented]);
        [library removeSetNamed:accented error:NULL];
    }
    Check([library saveSet:set named:@"X" error:NULL] && [[library availableNameForName:@"X"] isEqualToString:@"X 2"]
          && [[library availableNameForName:@"x"] isEqualToString:@"x 2"], @"a taken name gets a number");
    [library saveSet:set named:@"Y" error:NULL];
    NSError *error = nil;
    Check(![library renameSetNamed:@"X" to:@"Y" error:&error] && [error.domain isEqualToString:TSRegexFindErrorDomain] && [library setNamed:@"X" error:NULL],
          @"renaming onto another set is refused with our own message, and both are kept");
    Check([library renameSetNamed:@"X" to:@"x" error:NULL] && [library.setNames containsObject:@"x"] && ![library.setNames containsObject:@"X"], @"a change of case is a rename");
    for (NSString *bad in @[@"", @".hidden", @"a/b", @"a:b", @" lead", @"trail "])
        Check(![TSMultipleReplaceLibrary isValidName:bad], [@"not a name: " stringByAppendingString:bad]);
    for (NSString *bad in @[@"a/b", @".hidden", @" lead", @"trail "]) {
        NSError *badError = nil;
        Check(![library saveSet:set named:bad error:&badError] && badError, [@"a set is not saved under a bad name: " stringByAppendingString:bad]);
    }
    Check(![NSFileManager.defaultManager fileExistsAtPath:[directory URLByAppendingPathComponent:@".hidden.cotrpl"].path], @"no file for a bad name");

    NSURL *tsv = [directory.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"pairs.txt"];
    [@"alpha\tα\nbeta\tβ\nno tab\n" writeToURL:tsv atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSString *imported = [library importFileAtURL:tsv error:NULL];
    Check([imported isEqualToString:@"pairs"] && [library setNamed:@"pairs" error:NULL].rules.count == 2, @"import tab-separated text");
    NSURL *exported = [directory.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"pairs.cotrpl"];
    Check([library exportSetNamed:@"pairs" toURL:exported error:NULL], @"export a set");
    NSString *again = [library importFileAtURL:exported error:NULL];
    Check([again isEqualToString:@"pairs 2"] && [[library setNamed:@"pairs 2" error:NULL].rules isEqualToArray:[library setNamed:@"pairs" error:NULL].rules], @"import an exported definition under a new name");
    // CotEditor's .cotrpl and a .json are read as definitions; a file whose name cannot be a set's gets a fallback name.
    NSURL *cotrpl = [directory.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"From CotEditor.cotrpl"];
    [full.JSONData writeToURL:cotrpl atomically:YES];
    Check([[library importFileAtURL:cotrpl error:NULL] isEqualToString:@"From CotEditor"]
          && [[library setNamed:@"From CotEditor" error:NULL].rules isEqualToArray:full.rules], @"import CotEditor's .cotrpl as a definition");
    NSURL *badName = [directory.URLByDeletingLastPathComponent URLByAppendingPathComponent:@" lead.json"];
    [full.JSONData writeToURL:badName atomically:YES];
    NSString *fallback = TSAdvancedFindLocalized(@"MultipleReplace.Imported", @"Imported");
    Check(![fallback isEqualToString:@"MultipleReplace.Imported"] && [[library importFileAtURL:badName error:NULL] isEqualToString:fallback]
          && [[library importFileAtURL:badName error:NULL] isEqualToString:[fallback stringByAppendingString:@" 2"]],
          @"a file whose name cannot be a set's is imported under the localized fallback name, then with a number");
    NSURL *broken = [directory.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"broken.cotrpl"];
    [@"{\"replacements\": 3}" writeToURL:broken atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    error = nil;
    Check(![library importFileAtURL:broken error:&error] && error, @"a broken definition is refused with an error");
}

static void TestApplying(void)
{
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);

    NSString *text = @"Header line\n{\\bf 太字}、{\\it 斜体}。\nFooter";
    NSTextView *view = MakeView(text);
    NSColor *foreign = NSColor.systemPinkColor;
    [view.layoutManager addTemporaryAttribute:NSBackgroundColorAttributeName value:foreign forCharacterRange:NSMakeRange(0, 6)];
    [view.layoutManager addTemporaryAttribute:NSBackgroundColorAttributeName value:foreign forCharacterRange:NSMakeRange(text.length - 6, 6)];
    TSRegexMultipleReplace *set = Set(@[
        Rule(@"\\{\\\\bf\\s+([^}]*)\\}", @"\\\\textbf{$1}", YES, YES),
        Rule(@"\\{\\\\it\\s+([^}]*)\\}", @"\\\\textit{$1}", YES, YES),
        Rule(@"、", @"，", NO, YES),
        Rule(@"(", @"x", YES, YES),       // invalid: skipped
        Rule(@"。", @"．", NO, NO),       // disabled
    ]);
    TSRegexMultipleReplaceResult *result = Apply(controller, set, view, NO);
    Check([view.string isEqualToString:@"Header line\n\\textbf{太字}，\\textit{斜体}。\nFooter"], [@"rules run in order: " stringByAppendingString:view.string]);
    Check([result.counts isEqualToArray:@[@1, @1, @1, @0, @0]] && result.errors.count == 1 && result.errors[@3], @"counts per rule; the invalid rule is reported");
    Check([view.layoutManager temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:0 effectiveRange:NULL] == foreign
          && [view.layoutManager temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:view.string.length - 1 effectiveRange:NULL] == foreign,
          @"only the changed part is replaced: the text around it keeps its attributes");
    [view.undoManager undo];
    Check([view.string isEqualToString:text], @"one undo restores the text");

    view.string = @"a、b、c、d";
    view.selectedRanges = @[[NSValue valueWithRange:NSMakeRange(2, 3)]];
    result = Apply(controller, Set(@[Rule(@"、", @"，，", NO, YES)]), view, YES);
    Check([view.string isEqualToString:@"a、b，，c、d"] && NSEqualRanges(view.selectedRange, NSMakeRange(2, 4)), @"in selection, the selection follows the replacement");
    beeps = 0;
    result = Apply(controller, Set(@[Rule(@"z", @"y", NO, YES)]), view, NO);
    Check(result.totalCount == 0 && beeps == 1, @"nothing to replace beeps");

    view.string = @"x1 y2 x3";
    NSUInteger count = [controller highlightMultipleReplace:Set(@[Rule(@"x\\d", @"", YES, YES), Rule(@"y", @"", NO, YES)]) inTextView:view inSelection:NO];
    NSArray<NSValue *> *ranges = [TSAdvancedFindHighlights existingHighlightsForTextStorage:view.textStorage].ranges;
    Check(count == 3 && ranges.count == 3 && ranges[1].rangeValue.location == 3, @"highlight the matches of every rule, sorted");

    NSDictionary<NSNumber *, NSError *> *problems = TSMultipleReplaceProblems(Set(@[Rule(@"", @"a", NO, YES), Rule(@"[", @"", YES, YES), Rule(@"[", @"", NO, YES), Rule(@"(", @"", YES, NO)]));
    Check(problems.count == 2 && problems[@0] && problems[@1], @"an empty find string and an invalid pattern are problems; plain text and disabled rules are not");
    view.editable = NO;
    beeps = 0;
    Check(![controller applyMultipleReplace:Set(@[Rule(@"x", @"y", NO, YES)]) inTextView:view inSelection:NO completion:nil] && beeps == 1
          && [view.string isEqualToString:@"x1 y2 x3"], @"a read-only text view takes no multiple replacement");
}

/// The text field of a cell (cells hold their control in a cell view, to center it in the row).
static NSTextField *CellField(NSView *_Nullable view)
{
    return [view isKindOfClass:[NSTableCellView class]] ? ((NSTableCellView *)view).textField : (NSTextField *)view;
}

/// The columns' headers: the marks "Aa" (match case) and ".*" (regular expression) of the menus of recent searches, in
/// their order, each with a tooltip naming its option; Description. The cells show the same marks, framed while on; the
/// case mark is on while the rule does not ignore case.
static NSButton *_Nullable BadgeIn(NSView *_Nullable cell)
{
    for (NSView *view in cell.subviews)
        if ([view isKindOfClass:[NSButton class]])
            return (NSButton *)view;
    return nil;
}

static void TestHeaders(void)
{
    TSMultipleReplaceRuleTable *rules = [TSMultipleReplaceRuleTable new];
    NSTableView *table = rules.tableView;
    NSTableColumn *regex = [table tableColumnWithIdentifier:@"regex"], *matchCase = [table tableColumnWithIdentifier:@"case"];
    Check([regex.title isEqualToString:@".*"] && [regex.headerToolTip isEqualToString:TSAdvancedFindLocalized(@"AdvancedFind.RegularExpression", @"Regular expression")],
          @"the regular expression column is .*, with its name as the tooltip");
    Check([matchCase.title isEqualToString:@"Aa"] && [matchCase.headerToolTip isEqualToString:TSAdvancedFindLocalized(@"AdvancedFind.RecentSearch.MatchCase", @"Match case")],
          @"the case column is Aa, with Match case as the tooltip");
    NSArray<NSString *> *order = [table.tableColumns valueForKey:@"identifier"];
    Check([order isEqualToArray:@[@"enabled", @"find", @"replace", @"case", @"regex", @"note"]]
          && [[table tableColumnWithIdentifier:@"note"].title isEqualToString:TSAdvancedFindLocalized(@"MultipleReplace.Column.Note", @"Description")]
          && [table tableColumnWithIdentifier:@"enabled"].title.length == 0,
          @"the columns: on (no header), find, replace, Aa, .*, description (no column of results)");

    rules.set = Set(@[Rule(@"a", @"b", NO, YES)]);
    NSInteger caseColumn = [table columnWithIdentifier:@"case"], regexColumn = [table columnWithIdentifier:@"regex"];
    NSButton *caseBadge = BadgeIn([table viewAtColumn:caseColumn row:0 makeIfNecessary:YES]);
    NSButton *regexBadge = BadgeIn([table viewAtColumn:regexColumn row:0 makeIfNecessary:YES]);
    Check(caseBadge != nil && regexBadge != nil && caseBadge.state == NSControlStateValueOn && regexBadge.state == NSControlStateValueOff
          && [caseBadge.accessibilityRole isEqualToString:NSAccessibilityCheckBoxRole]
          && [caseBadge.toolTip isEqualToString:TSAdvancedFindLocalized(@"AdvancedFind.RecentSearch.MatchCase", @"Match case")],
          @"a rule that matches case shows Aa on and .* off, as check boxes named by their tooltips");
    if (caseBadge) {
        caseBadge.state = NSControlStateValueOff;
        [caseBadge sendAction:caseBadge.action to:caseBadge.target];
    }
    Check(rules.set.rules.firstObject.ignoresCase, @"turning Aa off makes the rule ignore case");
    NSButton *again = BadgeIn([table viewAtColumn:caseColumn row:0 makeIfNecessary:YES]);
    if (again) {
        again.state = NSControlStateValueOn;
        [again sendAction:again.action to:again.target];
    }
    Check(!rules.set.rules.firstObject.ignoresCase, @"turning Aa on again makes the rule match case");

    // Each mark is named for accessibility by its option.
    NSButton *named = BadgeIn([table viewAtColumn:caseColumn row:0 makeIfNecessary:YES]);
    NSString *matchCaseName = TSAdvancedFindLocalized(@"AdvancedFind.RecentSearch.MatchCase", @"Match case");
    id element = named ? NSAccessibilityUnignoredDescendant(named) : nil;
    Check([named.title isEqualToString:matchCaseName]
          && ([[element accessibilityLabel] isEqualToString:matchCaseName] || [[element accessibilityTitle] isEqualToString:matchCaseName])
          && [[element accessibilityRole] isEqualToString:NSAccessibilityCheckBoxRole],
          @"the case mark is a check box named Match case for accessibility");
    NSButton *namedRegex = BadgeIn([table viewAtColumn:regexColumn row:0 makeIfNecessary:YES]);
    Check([namedRegex.title isEqualToString:TSAdvancedFindLocalized(@"AdvancedFind.RegularExpression", @"Regular expression")],
          @"the regular expression mark is named Regular expression for accessibility");

    // A set that ignores case for plain rules: their Aa is off; regular expression rules, whose options do not
    // ignore case, keep their own Aa. Turning Aa on for one plain rule moves the set's ignoring case into the other
    // plain rules, which replace as before.
    rules.set = [[TSRegexMultipleReplace alloc] initWithRules:@[Rule(@"a", @"x", NO, YES), Rule(@"a", @"x", YES, YES), Rule(@"b", @"y", NO, YES)]
                                               textualOptions:TSRegexMultipleReplace.defaultTextualOptions | TSRegexFindIgnoreCase
                                     regularExpressionOptions:TSRegexMultipleReplace.defaultRegularExpressionOptions
                                            replacementSyntax:TSRegexReplacementSyntaxICU];
    __block TSRegexMultipleReplace *saved = nil;
    rules.setChangedHandler = ^(TSRegexMultipleReplace *set) { saved = set; };
    NSButton *plainCase = BadgeIn([table viewAtColumn:caseColumn row:0 makeIfNecessary:YES]);
    NSButton *regexCase = BadgeIn([table viewAtColumn:caseColumn row:1 makeIfNecessary:YES]);
    Check(plainCase.state == NSControlStateValueOff && plainCase.enabled,
          @"Aa of a plain rule is off, and can be turned on, when the set ignores case for plain rules");
    Check(regexCase.state == NSControlStateValueOn, @"Aa of a regular expression rule stays its own when only plain rules ignore case");
    NSArray<NSValue *> *caret = @[[NSValue valueWithRange:NSMakeRange(0, 0)]];
    TSRegexMultipleReplaceResult *result = [rules.set applyToString:@"a A b B" selectedRanges:caret inSelection:NO lineEnding:nil cancellation:nil];
    Check([result.string isEqualToString:@"x x y y"], @"the plain rules of that set ignore case, as their Aa shows");
    if (plainCase) {
        plainCase.state = NSControlStateValueOn;
        [plainCase sendAction:plainCase.action to:plainCase.target];
    }
    TSRegexMultipleReplace *after = rules.set;
    Check(saved == after && !(after.textualOptions & TSRegexFindIgnoreCase)
          && !after.rules[0].ignoresCase && !after.rules[1].ignoresCase && after.rules[2].ignoresCase,
          @"turning Aa on moves the set's ignoring case into the other plain rules and is saved");
    Check(BadgeIn([table viewAtColumn:caseColumn row:0 makeIfNecessary:YES]).state == NSControlStateValueOn
          && BadgeIn([table viewAtColumn:caseColumn row:2 makeIfNecessary:YES]).state == NSControlStateValueOff,
          @"after that the rule's Aa is on and the other plain rule's Aa stays off");
    result = [after applyToString:@"a A b B" selectedRanges:caret inSelection:NO lineEnding:nil cancellation:nil];
    Check([result.string isEqualToString:@"x A y y"], @"only the rule whose Aa was turned on matches case");
    rules.setChangedHandler = nil;

    // The status line names a selection that was not there from the start, and points only to rules with ⚠︎.
    {
        TSRegexMultipleReplace *three = Set(@[Rule(@"x", @"", NO, YES), Rule(@"y", @"Y", NO, YES), Rule(@"(", @"", YES, YES)]);
        NSString *noSelection = [NSBundle.mainBundle localizedStringForKey:@"There is no selection to search in." value:nil table:@"AdvancedFindEngine"];
        NSString *skipped = [NSString stringWithFormat:TSAdvancedFindLocalized(@"MultipleReplace.SkippedRules", @"(rule %@ skipped; see ⚠︎)"), @"3"];
        NSDictionary<NSNumber *, NSError *> *marked = TSMultipleReplaceProblems(three);
        NSArray *rows = @[@[@[], NSValue.class, @YES], @[@[@2], NSNull.null, @YES], @[@[@2], @"x", @NO]];
        for (NSArray *row in rows) {
            TSRegexMultipleReplace *used = [row[0] count] ? three : Set([three.rules subarrayWithRange:NSMakeRange(0, 2)]);
            NSRange selected = row[1] == NSValue.class || row[1] == NSNull.null ? NSMakeRange(1, 0) : NSMakeRange(1, 1);
            TSRegexMultipleReplaceResult *run = [used applyToString:@"Axy" selectedRanges:@[[NSValue valueWithRange:selected]] inSelection:YES lineEnding:nil cancellation:nil];
            BOOL isError = NO;
            NSString *message = [TSMultipleReplaceWindowController messageForResult:run isError:&isError];
            NSString *expected = [row[2] boolValue] ? noSelection
                                                    : [NSString stringWithFormat:TSAdvancedFindLocalized(@"AdvancedFind.Replaced", @"%lu replaced"), 1UL];
            if ([row[0] count])
                expected = [expected stringByAppendingFormat:@" %@", skipped];
            Check([message isEqualToString:expected] && isError == [row[2] boolValue] && (![row[0] count] || marked[@2] != nil),
                  [NSString stringWithFormat:@"multiple replace status for %@: %@", NSStringFromRange(selected), message]);
        }
    }

    // A selected row draws its marks in the selection's text color, readable on the accent color.
    rules.set = Set(@[Rule(@"a", @"b", NO, YES)]);
    NSButton *drawn = BadgeIn([table viewAtColumn:caseColumn row:0 makeIfNecessary:YES]);
    CGFloat (^lightest)(NSBackgroundStyle) = ^CGFloat(NSBackgroundStyle style) {
        drawn.cell.backgroundStyle = style;
        drawn.frame = NSMakeRect(0, 0, 32, 24);
        NSBitmapImageRep *rep = [drawn bitmapImageRepForCachingDisplayInRect:drawn.bounds];
        [drawn cacheDisplayInRect:drawn.bounds toBitmapImageRep:rep];
        CGFloat best = 0;
        for (NSInteger y = 0; y < rep.pixelsHigh; y++)
            for (NSInteger x = 0; x < rep.pixelsWide; x++) {
                NSColor *color = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                if (color.alphaComponent > 0.8)
                    best = MAX(best, MIN(color.redComponent, MIN(color.greenComponent, color.blueComponent)));
            }
        return best;
    };
    CGFloat normal = drawn ? lightest(NSBackgroundStyleNormal) : 1, selected = drawn ? lightest(NSBackgroundStyleEmphasized) : 0;
    Check(selected > 0.9 && normal < 0.9, @"a selected row draws Aa in the selection's text color, not the accent color");
    // On a selected row that is not emphasized (the window is not key), an option that is on is drawn in text color,
    // since the accent color is faint on the gray row.
    CGFloat (^blueness)(void) = ^CGFloat(void) {
        drawn.cell.backgroundStyle = NSBackgroundStyleNormal;
        drawn.frame = NSMakeRect(0, 0, 32, 24);
        NSBitmapImageRep *rep = [drawn bitmapImageRepForCachingDisplayInRect:drawn.bounds];
        [drawn cacheDisplayInRect:drawn.bounds toBitmapImageRep:rep];
        CGFloat most = 0;
        for (NSInteger y = 0; y < rep.pixelsHigh; y++)
            for (NSInteger x = 0; x < rep.pixelsWide; x++) {
                NSColor *color = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                if (color.alphaComponent > 0.8)
                    most = MAX(most, fabs(color.blueComponent - color.redComponent));
            }
        return most;
    };
    CGFloat unselectedBlue = drawn ? blueness() : 0;
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    NSTableRowView *rowView = [table rowViewAtRow:0 makeIfNecessary:NO];
    CGFloat selectedBlue = drawn && rowView.selected ? blueness() : 1;
    [table deselectAll:nil];
    Check(unselectedBlue > 0.3 && selectedBlue < 0.15,
          [NSString stringWithFormat:@"on a gray selected row Aa is drawn in text color, elsewhere in the accent color (%.2f, %.2f)", unselectedBlue, selectedBlue]);

    // A change of selection redraws the marks, also a gray selection, which does not change their background
    // style. The table sits in a window that is never shown.
    NSWindow *holder = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 300) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    holder.releasedWhenClosed = NO;
    table.frame = NSMakeRect(0, 0, 700, 300);
    [holder.contentView addSubview:table];
    [table reloadData];
    NSButton *watched = BadgeIn([table viewAtColumn:caseColumn row:0 makeIfNecessary:YES]);
    watched.needsDisplay = NO;
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    Check(watched != nil && watched.window == holder && watched.needsDisplay, @"selecting a row redraws its marks");
    [table deselectAll:nil];
    [table removeFromSuperview];

    // An option that is off is a button too: it is drawn in secondary text, not as faintly as in the menus.
    NSButton *offRegex = BadgeIn([table viewAtColumn:regexColumn row:0 makeIfNecessary:YES]);
    // The most opaque pixel of the mark: secondary text is about half opaque in both appearances, tertiary about
    // a quarter.
    CGFloat opaque = 0;
    if (offRegex) {
        offRegex.frame = NSMakeRect(0, 0, 32, 24);
        NSBitmapImageRep *rep = [offRegex bitmapImageRepForCachingDisplayInRect:offRegex.bounds];
        [offRegex cacheDisplayInRect:offRegex.bounds toBitmapImageRep:rep];
        for (NSInteger y = 0; y < rep.pixelsHigh; y++)
            for (NSInteger x = 0; x < rep.pixelsWide; x++)
                opaque = MAX(opaque, [rep colorAtX:x y:y].alphaComponent);
    }
    Check(opaque > 0.4, [NSString stringWithFormat:@"an option that is off is drawn in secondary text, readable on the rows (%.2f)", opaque]);
}

/// A click on a segment of a momentary control, which keeps no selection outside a real click.
static void ClickSegment(NSSegmentedControl *control, NSInteger segment)
{
    NSSegmentSwitchTracking tracking = control.trackingMode;
    control.trackingMode = NSSegmentSwitchTrackingSelectOne;
    control.selectedSegment = segment;
    [control sendAction:control.action to:control.target];
    control.trackingMode = tracking;
}

/// The set's options, ＋|− of the rules and − of the sets: gray unless they can act.
static void CheckButtons(TSMultipleReplaceWindowController *window, BOOL options, BOOL add, BOOL remove, BOOL removeSet, NSString *name)
{
    [window updateButtons];
    BOOL ok = window.optionsButton.enabled == options && [window.ruleButtons isEnabledForSegment:0] == add
           && [window.ruleButtons isEnabledForSegment:1] == remove && window.removeSetButton.enabled == removeSet;
    if (!ok)
        printf("  options %d add %d remove %d remove set %d\n", window.optionsButton.enabled, [window.ruleButtons isEnabledForSegment:0],
               [window.ruleButtons isEnabledForSegment:1], window.removeSetButton.enabled);
    Check(ok, name);
}

static void TestRuleTable(void)
{
    TSMultipleReplaceRuleTable *table = [TSMultipleReplaceRuleTable new];
    __block TSRegexMultipleReplace *changed = nil;
    table.setChangedHandler = ^(TSRegexMultipleReplace *set) { changed = set; };
    table.set = Set(@[Rule(@"a", @"1", NO, YES), Rule(@"b", @"2", NO, YES), Rule(@"c", @"3", NO, YES), Rule(@"d", @"4", NO, YES)]);
    Check(table.tableView.numberOfRows == 4, @"one row per rule");
    [table moveRulesAtIndexes:[NSIndexSet indexSetWithIndex:3] toRow:0];
    Check([[changed.rules valueForKey:@"findString"] isEqualToArray:@[@"d", @"a", @"b", @"c"]], @"drag the last rule to the top");
    NSMutableIndexSet *two = [NSMutableIndexSet indexSetWithIndex:0];
    [two addIndex:2];
    [table moveRulesAtIndexes:two toRow:4];
    Check([[changed.rules valueForKey:@"findString"] isEqualToArray:@[@"a", @"c", @"d", @"b"]], @"drag two rules to the end");
    [table moveRulesAtIndexes:[NSIndexSet indexSetWithIndex:0] toRow:2];
    Check([[changed.rules valueForKey:@"findString"] isEqualToArray:@[@"c", @"a", @"d", @"b"]], @"drag the first rule below the second");
    [table moveRulesAtIndexes:[NSIndexSet indexSetWithIndex:1] toRow:0];
    [table.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [table removeSelectedRules];
    Check([[changed.rules valueForKey:@"findString"] isEqualToArray:@[@"a", @"d", @"b"]], @"remove the selected rule");
    [table.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [table addRule];
    Check(changed.rules.count == 4 && changed.rules[1].findString.length == 0, @"a new rule goes after the selection");
    [table replaceRuleAtIndex:0 withRule:Rule(@"a", @"1", YES, NO)];
    Check(changed.rules[0].usesRegularExpression && !changed.rules[0].enabled, @"editing a rule keeps the rest");
    TSRegexMultipleReplace *before = changed;
    // Before anything is applied, a rule that cannot be used shows ⚠︎ at the end of its find cell, with the reason.
    table.set = Set(@[Rule(@"ok", @"", NO, YES), Rule(@"(", @"", YES, YES), Rule(@"", @"x", NO, YES), Rule(@"(", @"", YES, NO)]);
    NSTableColumn *problemColumn = [table.tableView tableColumnWithIdentifier:@"find"];
    NSMutableArray<NSString *> *marks = [NSMutableArray array];
    for (NSInteger row = 0; row < 4; row++) {
        NSView *cell = [table tableView:table.tableView viewForTableColumn:problemColumn row:row];
        NSTextField *mark = nil;
        for (NSView *v in cell.subviews)
            if ([v.identifier isEqualToString:@"problem"])
                mark = (NSTextField *)v;
        [marks addObject:[mark.stringValue isEqualToString:@"⚠︎"] && mark.toolTip.length > 0 && [CellField(cell).toolTip isEqualToString:mark.toolTip] ? @"!" : @"-"];
    }
    Check([marks isEqualToArray:@[@"-", @"!", @"!", @"-"]], [@"⚠︎ on the invalid and the empty rule only: " stringByAppendingString:[marks componentsJoinedByString:@""]]);
    table.set = before;
    // The cells are plain unless a styler colors them (the place for the coloring of the fields).
    NSTableColumn *findColumn = [table.tableView tableColumnWithIdentifier:@"find"];
    NSTextField *plain = CellField([table tableView:table.tableView viewForTableColumn:findColumn row:0]);
    Check([plain.attributedStringValue attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] != NSColor.systemPinkColor, @"plain cells");
    table.fieldStyler = ^NSAttributedString *(NSString *string, TSRegexReplacementRule *rule, TSMultipleReplaceRuleField field, TSRegexFindOptions options, NSDictionary *attributes) {
        NSMutableDictionary *pink = [attributes mutableCopy];
        pink[NSForegroundColorAttributeName] = NSColor.systemPinkColor;
        return field == TSMultipleReplaceRuleFieldFind ? [[NSAttributedString alloc] initWithString:string attributes:pink] : nil;
    };
    NSTextField *styled = CellField([table tableView:table.tableView viewForTableColumn:findColumn row:0]);
    NSTextField *replacement = CellField([table tableView:table.tableView viewForTableColumn:[table.tableView tableColumnWithIdentifier:@"replace"] row:0]);
    Check([styled.attributedStringValue attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] == NSColor.systemPinkColor
          && [replacement.stringValue isEqualToString:changed.rules[0].replaceString], @"the styler colors a field; a nil result leaves it plain");
}

static void TestOptionsForm(void)
{
    // A set's rules choose their own kind, so both sections stay changeable whatever the panel would do.
    TSAdvancedFindOptionsForm *form = [[TSAdvancedFindOptionsForm alloc] initWithStyle:TSAdvancedFindOptionsFormStyleSet textualOptions:0
                                                                regularExpressionOptions:TSRegexFindRegularExpression replacementSyntax:TSRegexReplacementSyntaxOgreKit];
    form.usesRegularExpression = YES;
    NSUInteger text = 0, unescapes = 0;
    for (NSView *v in form.view.arrangedSubviews)
        if ([v isKindOfClass:[NSButton class]] && ((NSButton *)v).enabled) {
            text += [v.identifier isEqualToString:@"text"];
            unescapes += [v.identifier isEqualToString:@"unescapes"];
        }
    Check(text == 5, @"a set's text options can always be changed");
    Check(unescapes == 0, @"unescaping belongs to the ICU syntax only");
    TSAdvancedFindOptionsForm *panel = [[TSAdvancedFindOptionsForm alloc] initWithStyle:TSAdvancedFindOptionsFormStylePanel textualOptions:0
                                                                 regularExpressionOptions:TSRegexFindRegularExpression replacementSyntax:TSRegexReplacementSyntaxICU];
    text = 0;
    for (NSView *v in panel.view.arrangedSubviews)
        text += [v isKindOfClass:[NSButton class]] && ((NSButton *)v).enabled && [v.identifier isEqualToString:@"text"];
    Check(text == 0, @"in the panel, text options wait while regular expressions are on");
}

static void TestWindow(NSURL *directory)
{
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:directory];
    library.usesTrash = NO;
    [library saveSet:Set(@[Rule(@"cat", @"dog", NO, YES), Rule(@"(", @"", YES, YES)]) named:@"A" error:NULL];
    [library saveSet:Set(@[Rule(@"dog", @"bird", NO, YES)]) named:@"B" error:NULL];
    TSAdvancedFindController *controller = MakeController(NULL);
    TSMultipleReplaceWindowController *window = [[TSMultipleReplaceWindowController alloc] initWithFindController:controller library:library];
    Check([window.selectedSetName isEqualToString:@"A"] && window.ruleTable.set.rules.count == 2, @"the first set is shown");
    NSTextView *view = MakeView(@"cat cat");
    view.undoManager.groupsByEvent = NO;
    [view.undoManager beginUndoGrouping]; // one group for the window's runs; they are not undone here
    Check([window replaceAllInTextView:view] && TSTestWaitForTask(controller, 60) && [view.string isEqualToString:@"dog dog"], @"replace all runs the shown set");
    Check([window.statusField.stringValue containsString:@"2"], @"the status reports the result");
    [window selectSetNamed:@"B"];
    [window highlightInTextView:view];
    Check([TSAdvancedFindHighlights existingHighlightsForTextStorage:view.textStorage].ranges.count == 2, @"highlight runs the shown set");
    window.inSelection = YES;
    view.selectedRange = NSMakeRange(0, 3);
    [window replaceAllInTextView:view];
    TSTestWaitForTask(controller, 60);
    Check([view.string isEqualToString:@"bird dog"], @"in selection");
    [view.undoManager endUndoGrouping];
    [window.ruleTable replaceRuleAtIndex:0 withRule:Rule(@"dog", @"fish", NO, YES)];
    Check([[library setNamed:@"B" error:NULL].rules.firstObject.replaceString isEqualToString:@"fish"], @"an edit is saved at once");

    NSView *options = [window makeOptionsView];
    NSUInteger text = 0, regex = 0;
    NSMutableArray<NSView *> *pending = [options.subviews mutableCopy];
    while (pending.count) {
        NSView *v = pending.lastObject;
        [pending removeLastObject];
        [pending addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSButton class]] && ((NSButton *)v).enabled)
            text += [v.identifier isEqualToString:@"text"], regex += [v.identifier isEqualToString:@"regex"];
    }
    Check(text == 5 && regex == 7, @"a set can change both kinds of options: its rules choose");
    NSButton *wholeWord = nil;
    pending = [options.subviews mutableCopy];
    while (pending.count && !wholeWord) {
        NSView *v = pending.lastObject;
        [pending removeLastObject];
        [pending addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSButton class]] && v.tag == (NSInteger)TSRegexFindWholeWord)
            wholeWord = (NSButton *)v;
    }
    [wholeWord performClick:nil];
    Check(([library setNamed:@"B" error:NULL].textualOptions & TSRegexFindWholeWord) != 0, @"an option of the set is saved");
    // Read-only target: Replace All is gray, Highlight is not.
    TSAdvancedFindController.testTargetTextView = view;
    view.editable = NO;
    [window updateButtons];
    NSControl *replaceButton = nil, *highlightButton = nil;
    NSMutableArray<NSView *> *all = [window.window.contentView.subviews mutableCopy];
    while (all.count) {
        NSView *v = all.lastObject;
        [all removeLastObject];
        if (![v isKindOfClass:[NSComboButton class]]) // Replace All ▾ is one control, whatever it is made of
            [all addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSControl class]] && ((NSControl *)v).action == @selector(replaceAll:)) replaceButton = (NSControl *)v;
        if ([v isKindOfClass:[NSButton class]] && ((NSButton *)v).action == @selector(highlight:)) highlightButton = (NSButton *)v;
    }
    Check([replaceButton isKindOfClass:[NSComboButton class]] && [((NSComboButton *)replaceButton).menu.itemArray.firstObject.identifier isEqualToString:@"TSTeXRootSearch.multipleReplaceItem"],
          @"Replace All has ▾ with the item of the TeX sources of the root");
    Check(replaceButton && !replaceButton.enabled && highlightButton.enabled, @"Replace All is gray for a read-only text view");
    view.editable = YES;
    [window updateButtons];
    Check(replaceButton.enabled, @"and not for an editable one");
    TSAdvancedFindController.testTargetTextView = nil;
    // A broken set: the error is shown, the table is empty, nothing is overwritten.
    NSURL *brokenURL = [directory URLByAppendingPathComponent:@"C broken.json"];
    [@"{\"replacements\": 3}" writeToURL:brokenURL atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [window reloadSets];
    [window selectSetNamed:@"C broken"];
    Check(window.ruleTable.set == nil && window.statusField.stringValue.length > 0
          && [[NSString stringWithContentsOfURL:brokenURL encoding:NSUTF8StringEncoding error:NULL] isEqualToString:@"{\"replacements\": 3}"],
          @"a broken set shows its error and is left as it is");
    CheckButtons(window, NO, NO, NO, YES, @"a broken set: no options and no rules, but it can be moved to the Trash");
    Check(!window.window.isVisible, @"the window is never shown");
}

/// An empty folder: no set, an empty table, and nothing to apply.
static void TestEmptyWindow(void)
{
    NSURL *directory = TemporaryLibraryDirectory();
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:directory];
    NSUInteger beeps = 0;
    TSMultipleReplaceWindowController *window = [[TSMultipleReplaceWindowController alloc] initWithFindController:MakeController(&beeps) library:library];
    NSTextView *view = MakeView(@"text");
    Check(window.selectedSetName == nil && window.ruleTable.set == nil && window.ruleTable.tableView.numberOfRows == 0 && window.statusField.stringValue.length == 0,
          @"an empty folder shows no set, no rule and no message");
    Check(![window replaceAllInTextView:view] && ![window highlightInTextView:view] && beeps == 2 && [view.string isEqualToString:@"text"],
          @"with no set, Replace All and Highlight beep and change nothing");
    Check(![NSFileManager.defaultManager fileExistsAtPath:directory.path], @"nothing is written into an empty folder");
    CheckButtons(window, NO, NO, NO, NO, @"no set: the options, ＋|− and − of the sets are gray");
    NSMenuItem *duplicate = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(duplicateSet:) keyEquivalent:@""];
    NSMenuItem *import = [[NSMenuItem alloc] initWithTitle:@"" action:NSSelectorFromString(@"importSet:") keyEquivalent:@""];
    Check(![(id<NSUserInterfaceValidations>)window validateUserInterfaceItem:duplicate] && [(id<NSUserInterfaceValidations>)window validateUserInterfaceItem:import],
          @"no set: Duplicate is gray, Import is not");
    NSUInteger helpButtons = 0;
    NSMutableArray<NSView *> *views = [window.window.contentView.subviews mutableCopy];
    while (views.count) {
        NSView *v = views.lastObject;
        [views removeLastObject];
        [views addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSButton class]] && ((NSButton *)v).bezelStyle == NSBezelStyleHelpButton)
            helpButtons++;
    }
    Check(window.optionsButton.action == @selector(showOptions:) && helpButtons == 0 && ![window respondsToSelector:NSSelectorFromString(@"showHelp:")],
          @"the window has no help button");
    [window addSet:nil];
    Check(window.selectedSetName.length > 0 && library.setNames.count == 1 && window.ruleTable.tableView.numberOfRows == 1, @"a new set has one empty rule and is saved");
    CheckButtons(window, YES, YES, NO, YES, @"a set: the options and ＋ can be used, − waits for a selected rule");
    Check([(id<NSUserInterfaceValidations>)window validateUserInterfaceItem:duplicate], @"a set: Duplicate can be used");
    [window.ruleTable.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    CheckButtons(window, YES, YES, YES, YES, @"a selected rule: − can be used");
    ClickSegment(window.ruleButtons, 1);
    Check(window.ruleTable.tableView.numberOfRows == 0 && [library setNamed:(NSString *_Nonnull)window.selectedSetName error:NULL].rules.count == 0, @"− removes the rule");
    CheckButtons(window, YES, YES, NO, YES, @"a set without rules: its options can still be opened");
    ClickSegment(window.ruleButtons, 0);
    Check(window.ruleTable.tableView.numberOfRows == 1, @"＋ adds a rule");
    [NSFileManager.defaultManager removeItemAtURL:directory.URLByDeletingLastPathComponent error:NULL];
}

/// The Find submenu as OgreKit makes it at launch when the find method is OgreKit: its own items, without
/// performFindPanelAction: and without Jump to Selection. The items join it at the end, once.
static void TestOgreKitMenu(void)
{
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *editItem = [main addItemWithTitle:@"Edit" action:NULL keyEquivalent:@""];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    editItem.submenu = edit;
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    NSMenuItem *findItem = [edit addItemWithTitle:@"Find" action:NULL keyEquivalent:@""];
    NSMenu *find = [[NSMenu alloc] initWithTitle:@"Find"];
    findItem.submenu = find;
    [find addItemWithTitle:@"Find…" action:NSSelectorFromString(@"showFindPanel:") keyEquivalent:@"f"];
    [find addItemWithTitle:@"Find Next" action:NSSelectorFromString(@"findNext:") keyEquivalent:@"g"];
    [find addItemWithTitle:@"Use Selection for Find" action:NSSelectorFromString(@"useSelectionForFind:") keyEquivalent:@"e"];
    NSURL *directory = TemporaryLibraryDirectory();
    [TSMultipleReplaceMenu installInMainMenu:main directory:directory];
    [TSMultipleReplaceMenu installInMainMenu:main directory:directory];
    TSMultipleReplaceMenu.sharedMenu.library.usesTrash = NO;
    Check(find.numberOfItems == 6 && [find itemAtIndex:3].separatorItem && [find itemAtIndex:4].action == @selector(showMultipleReplace:)
          && [find itemAtIndex:5].submenu && [[find itemAtIndex:0].title isEqualToString:@"Find…"] && edit.numberOfItems == 2,
          @"OgreKit's Find submenu gets the items at its end, once, and keeps its own");
}

/// The Find submenu's items, in a menu like TeXShop's.
static void TestMenu(void)
{
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *editItem = [main addItemWithTitle:@"Edit" action:NULL keyEquivalent:@""];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    editItem.submenu = edit;
    NSMenuItem *findItem = [edit addItemWithTitle:@"Find" action:NULL keyEquivalent:@""];
    NSMenu *find = [[NSMenu alloc] initWithTitle:@"Find"];
    findItem.submenu = find;
    [find addItemWithTitle:@"Find…" action:@selector(performFindPanelAction:) keyEquivalent:@"f"].tag = NSFindPanelActionShowFindPanel;
    [find addItemWithTitle:@"Find Next" action:@selector(performFindPanelAction:) keyEquivalent:@"g"].tag = NSFindPanelActionNext;
    [find addItemWithTitle:@"Jump to Selection" action:@selector(centerSelectionInVisibleArea:) keyEquivalent:@"j"];
    [find addItemWithTitle:@"Marks" action:NULL keyEquivalent:@""];
    NSURL *directory = TemporaryLibraryDirectory();
    [TSMultipleReplaceMenu installInMainMenu:main directory:directory];
    [TSMultipleReplaceMenu installInMainMenu:main directory:directory];
    TSMultipleReplaceMenu.sharedMenu.library.usesTrash = NO;
    Check(find.numberOfItems == 7, @"three items added once, even when installed twice");
    NSMenuItem *show = [find itemAtIndex:4], *sets = [find itemAtIndex:5];
    Check([find itemAtIndex:3].separatorItem && show.action == @selector(showMultipleReplace:) && [show.identifier isEqualToString:@"TSShortcut.showMultipleReplace:.0"]
          && show.keyEquivalent.length == 0 && sets.submenu && [[find itemAtIndex:6].title isEqualToString:@"Marks"],
          @"after Jump to Selection: a separator, Edit Multiple Replace… (a shortcut command without a key) and the sets");
    TSMultipleReplaceMenu *menu = TSMultipleReplaceMenu.sharedMenu;
    // The menu's library writes the bundled samples into the new folder the first time the menu is checked.
    NSURL *bundled = [NSBundle.mainBundle URLForResource:@"MultipleReplaceSamples" withExtension:nil];
    Check(bundled && [menu.library.samplesDirectory isEqual:bundled], @"the menu's library has the bundled samples");
    Check(![NSFileManager.defaultManager fileExistsAtPath:directory.path], @"installing the menu writes nothing");
    Check(menu && [menu validateMenuItem:sets] && menu.library.setNames.count == 2, @"the first look at the menu writes the two samples, and lists them");
    for (NSString *name in menu.library.setNames)
        [menu.library removeSetNamed:name error:NULL];
    Check(menu && ![menu validateMenuItem:sets], @"no set: the submenu is gray (the samples removed are not written again)");
    menu.findController.beepHandler = ^{};
    [menu.library saveSet:Set(@[Rule(@"cat", @"dog", NO, YES)]) named:@"Pets" error:NULL];
    [menu.library saveSet:Set(@[Rule(@"a", @"b", NO, YES)]) named:@"Letters" error:NULL];
    [menu menuNeedsUpdate:(NSMenu *_Nonnull)sets.submenu];
    Check([menu validateMenuItem:sets] && sets.submenu.numberOfItems == 2 && [[sets.submenu itemAtIndex:0].title isEqualToString:@"Letters"],
          @"the submenu lists the sets in order");
    NSTextView *view = MakeView(@"cat and cat");
    TSAdvancedFindController.testTargetTextView = view;
    NSMenuItem *pets = [sets.submenu itemAtIndex:1];
    Check([menu validateMenuItem:pets], @"a set can be applied to an editable text view");
    [menu applySet:pets];
    TSTestWaitForTask(menu.findController, 60);
    Check([view.string isEqualToString:@"dog and dog"], @"choosing a set applies it to the whole text");
    [view.undoManager undo];
    Check([view.string isEqualToString:@"cat and cat"], @"in one undo step");
    view.editable = NO;
    Check(![menu validateMenuItem:pets], @"not to a read-only one");
    TSAdvancedFindController.testTargetTextView = nil;
    [menu showMultipleReplace:nil];
    Check(!menu.windowController.window.isVisible && [menu.windowController.selectedSetName isEqualToString:@"Letters"], @"the window opens on the first set (never shown here)");
    [NSFileManager.defaultManager removeItemAtURL:directory.URLByDeletingLastPathComponent error:NULL];
}

/// Windows that are never shown do not draw buttons; each button's own cell is drawn at its measured frame
/// at its measured frame. Window glass and translucency are not reproduced.
/// A sidebar's material blends with what is behind the window, which an offscreen image does not have: its
/// contents are drawn as within the window. The selection of a source list is a material too, which is drawn black:
/// the selected row gets the color of a selection in a window that is not key instead.
static void DrawMaterialsWithinWindow(NSView *view)
{
    NSMutableArray<NSView *> *pendingEffects = [view.subviews mutableCopy];
    while (pendingEffects.count) {
        NSView *v = pendingEffects.lastObject;
        [pendingEffects removeLastObject];
        [pendingEffects addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSVisualEffectView class]])
            ((NSVisualEffectView *)v).blendingMode = NSVisualEffectBlendingModeWithinWindow;
        if ([v isKindOfClass:[NSVisualEffectView class]] && [v.superview isKindOfClass:[NSTableRowView class]]) {
            v.hidden = YES;
            ((NSTableRowView *)v.superview).backgroundColor = NSColor.unemphasizedSelectedContentBackgroundColor;
        }
    }
}

static BOOL WritePNG(NSView *view, NSAppearance *appearance, NSString *path)
{
    __block BOOL written = NO;
    [appearance performAsCurrentDrawingAppearance:^{
        DrawMaterialsWithinWindow(view);
        [view layoutSubtreeIfNeeded];
        [view displayIfNeeded];
        DrawMaterialsWithinWindow(view); // the rows made by the layout too
        NSBitmapImageRep *raw = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        if (!raw)
            return;
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:raw];
        NSImage *image = [[NSImage alloc] initWithSize:view.bounds.size];
        [image lockFocus];
        [NSColor.windowBackgroundColor setFill];
        NSRectFill(view.bounds);
        NSImage *cached = [[NSImage alloc] initWithSize:view.bounds.size];
        [cached addRepresentation:raw];
        [cached drawInRect:view.bounds fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        NSMutableArray<NSView *> *pending = [view.subviews mutableCopy];
        while (pending.count) {
            NSView *v = pending.lastObject;
            [pending removeLastObject];
            [pending addObjectsFromArray:v.subviews];
            if (!([v isKindOfClass:[NSButton class]] || [v isKindOfClass:[NSSegmentedControl class]]) || v.isHiddenOrHasHiddenAncestor)
                continue;
            NSRect frame = [v convertRect:v.bounds toView:view];
            // Only the part that the scroll views show: rows scrolled out of a table are not drawn.
            NSRect visible = [v convertRect:v.visibleRect toView:view];
            if (NSIsEmptyRect(visible))
                continue;
            [NSGraphicsContext saveGraphicsState];
            NSRectClip(NSMakeRect(NSMinX(visible), view.isFlipped ? NSHeight(view.bounds) - NSMaxY(visible) : NSMinY(visible), NSWidth(visible), NSHeight(visible)));
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform translateXBy:frame.origin.x yBy:view.isFlipped ? NSHeight(view.bounds) - NSMaxY(frame) : frame.origin.y];
            if (v.isFlipped) {
                [transform translateXBy:0 yBy:frame.size.height];
                [transform scaleXBy:1 yBy:-1];
            }
            [transform concat];
            [[(NSControl *)v cell] drawWithFrame:v.bounds inView:v];
            [NSGraphicsContext restoreGraphicsState];
        }
        [image unlockFocus];
        NSBitmapImageRep *painted = [[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
        written = [[painted representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    }];
    return written;
}

/// A label shows all of its text: one line wide enough, or lines that wrap within its height.
static int CheckLabelFits(NSTextField *label, NSString *name)
{
    NSString *text = label.stringValue;
    if (text.length == 0)
        return 0;
    NSSize frame = label.frame.size;
    NSCell *cell = label.cell;
    BOOL wraps = !cell.usesSingleLineMode && (cell.lineBreakMode == NSLineBreakByWordWrapping || cell.lineBreakMode == NSLineBreakByCharWrapping);
    BOOL cut = wraps ? [cell cellSizeForBounds:NSMakeRect(0, 0, frame.width, CGFLOAT_MAX)].height > frame.height + 0.5
                     : cell.cellSize.width > frame.width + 0.5;
    if (cut)
        printf("FAIL %s: label cut: %s (%.0f wide, needs %.0f)\n", name.UTF8String, text.UTF8String, frame.width, cell.cellSize.width);
    return cut ? 1 : 0;
}

/// Every control inside the view, at least `rightInset` points from its right edge, with a title that fits.
static int CheckLayoutInset(NSView *root, NSString *name, CGFloat rightInset)
{
    int count = 0;
    NSMutableArray<NSView *> *pending = [root.subviews mutableCopy];
    while (pending.count) {
        NSView *v = pending.lastObject;
        [pending removeLastObject];
        if (![v isKindOfClass:[NSScrollView class]])
            [pending addObjectsFromArray:v.subviews];
        if (!([v isKindOfClass:[NSControl class]] || [v isKindOfClass:[NSScrollView class]]) || v.isHiddenOrHasHiddenAncestor)
            continue;
        NSRect frame = [v convertRect:v.bounds toView:root];
        NSString *title = [v isKindOfClass:[NSButton class]] ? [(NSButton *)v title]
                        : [v isKindOfClass:[NSTextField class]] ? [NSString stringWithFormat:@"%@ “%@”", NSStringFromClass(v.class), ((NSTextField *)v).stringValue]
                        : NSStringFromClass(v.class);
        if (rightInset > 0 && NSMaxX(frame) > NSMaxX(root.bounds) - rightInset) {
            printf("FAIL %s: no right inset: %s\n", name.UTF8String, title.UTF8String);
            count++;
        }
        if (!NSContainsRect(NSInsetRect(root.bounds, -0.5, -0.5), frame)) {
            printf("FAIL %s: outside: %s\n", name.UTF8String, title.UTF8String);
            count++;
        }
        if ([v isKindOfClass:[NSButton class]] && title.length > 0 && v.frame.size.width + 0.5 < v.fittingSize.width) {
            printf("FAIL %s: title cut: %s\n", name.UTF8String, title.UTF8String);
            count++;
        }
        if ([v isKindOfClass:[NSComboButton class]] && v.frame.size.width + 0.5 < v.fittingSize.width) {
            printf("FAIL %s: title cut: %s\n", name.UTF8String, [(NSComboButton *)v title].UTF8String);
            count++;
        }
        if ([v isKindOfClass:[NSTextField class]] && !((NSTextField *)v).isEditable)
            count += CheckLabelFits((NSTextField *)v, name);
    }
    return count;
}



/// Every cell's control is centered in its row's height and lies within the row.
static int CheckCellsCentered(NSTableView *table, NSString *name)
{
    int count = 0;
    for (NSInteger row = 0; row < table.numberOfRows; row++) {
        NSRect rowRect = [table rectOfRow:row];
        for (NSInteger column = 0; column < table.numberOfColumns; column++) {
            NSView *cell = [table viewAtColumn:column row:row makeIfNecessary:YES];
            [cell layoutSubtreeIfNeeded];
            // Every part of the cell (the ⚠︎ of a find cell too)
            for (NSView *control in [cell isKindOfClass:[NSTableCellView class]] ? cell.subviews : @[cell]) {
                // Its own height, centered: a control stretched over the row draws its text at the top.
                NSRect frame = [control convertRect:control.bounds toView:table];
                CGFloat natural = control.intrinsicContentSize.height;
                if (fabs(NSMidY(frame) - NSMidY(rowRect)) > 1 || NSMinY(frame) < NSMinY(rowRect) - 0.5 || NSMaxY(frame) > NSMaxY(rowRect) + 0.5
                    || (natural > 0 && NSHeight(frame) > natural + 1)) {
                    printf("FAIL %s: row %ld column %s is not centered (%.1f, row %.1f)\n", name.UTF8String, (long)row,
                           table.tableColumns[(NSUInteger)column].identifier.UTF8String, NSMidY(frame), NSMidY(rowRect));
                    count++;
                }
            }
            // The ⚠︎ is inside the cell and does not cover the text field.
            NSView *mark = nil, *field = cell.subviews.firstObject;
            for (NSView *v in cell.subviews)
                if ([v.identifier isEqualToString:@"problem"])
                    mark = v;
            NSRect markRect = [mark alignmentRectForFrame:mark.frame], fieldRect = [field alignmentRectForFrame:field.frame]; // as drawn
            if (mark && (NSMaxX(markRect) > NSWidth(cell.bounds) + 0.5 || NSMaxX(fieldRect) > NSMinX(markRect) + 0.5)) {
                printf("FAIL %s: row %ld the ⚠︎ is outside the cell or over the text (cell %s field %s mark %s)\n", name.UTF8String, (long)row, NSStringFromRect(cell.bounds).UTF8String, NSStringFromRect(field.frame).UTF8String, NSStringFromRect(mark.frame).UTF8String);
                count++;
            }
        }
    }
    return count;
}

/// Buttons side by side are the same height: none is bigger than its neighbours.
static int CheckSameHeight(NSArray<NSView *> *views, CGFloat tolerance, NSString *name)
{
    CGFloat low = CGFLOAT_MAX, high = 0;
    for (NSView *v in views) {
        CGFloat height = NSHeight([v alignmentRectForFrame:v.frame]); // the control as drawn, without the room for its symbol
        low = MIN(low, height);
        high = MAX(high, height);
    }
    if (high - low <= tolerance)
        return 0;
    printf("FAIL %s: heights from %.1f to %.1f\n", name.UTF8String, low, high);
    return 1;
}

/// The text field of a table cell: the cell itself, or the field inside it.
static NSTextField *_Nullable TSTextFieldIn(NSView *_Nullable view)
{
    if ([view isKindOfClass:[NSTextField class]])
        return (NSTextField *)view;
    for (NSView *subview in view.subviews) {
        NSTextField *field = TSTextFieldIn(subview);
        if (field)
            return field;
    }
    return nil;
}

/// The list of sets fits its visible width as it is now: the table and every row as wide as the visible list, the
/// names taking most of it, no sideways offset or scrolling, and the selection, as AppKit draws it, inside on both
/// ends (rounded, not cut by the edge of the sidebar). The selected name, and so the field that renames it with its
/// focus ring, ends as far inside the selection as it starts.
static int CheckSetListFitsNow(TSMultipleReplaceWindowController *window, NSString *name)
{
    // The sets' list is above the bar under it (TSListBottomBar), in the sidebar.
    NSScrollView *setScroll = (NSScrollView *)window.removeSetButton.superview.superview.superview.subviews.firstObject;
    NSTableView *sets = (NSTableView *)setScroll.documentView;
    [window.window.contentView layoutSubtreeIfNeeded];
    [setScroll layoutSubtreeIfNeeded];
    [sets displayIfNeeded];
    NSClipView *clip = setScroll.contentView;
    NSTableColumn *column = sets.tableColumns.firstObject;
    CGFloat visible = NSWidth(clip.bounds);
    CGFloat rowEnd = 0, selectionEnd = 0, selectionStart = visible, nameStart = -1, nameEnd = -1;
    for (NSInteger row = 0; row < sets.numberOfRows; row++) {
        NSTableRowView *rowView = [sets rowViewAtRow:row makeIfNecessary:YES];
        rowEnd = MAX(rowEnd, NSMaxX([rowView convertRect:rowView.bounds toView:clip]));
        rowEnd = MAX(rowEnd, NSMaxX([sets rectOfRow:row]));
        if (!rowView.selected)
            continue;
        [rowView layoutSubtreeIfNeeded];
        for (NSView *v in rowView.subviews)
            if ([v isKindOfClass:[NSVisualEffectView class]]) { // the selection AppKit draws
                NSRect frame = [v convertRect:v.bounds toView:clip];
                selectionEnd = MAX(selectionEnd, NSMaxX(frame));
                selectionStart = MIN(selectionStart, NSMinX(frame));
            }
        // The name, and the field a rename edits in its place with its focus ring, inside the selection.
        NSTextField *field = TSTextFieldIn([sets viewAtColumn:0 row:row makeIfNecessary:NO]);
        [field.superview layoutSubtreeIfNeeded];
        NSRect fieldFrame = [field convertRect:field.bounds toView:clip];
        nameStart = NSMinX(fieldFrame);
        nameEnd = NSMaxX(fieldFrame);
    }
    BOOL fits = fabs(NSWidth(sets.frame) - visible) <= 0.5 && rowEnd <= visible + 0.5 && column.width >= visible - 40 && column.width <= visible
             && selectionEnd <= visible - 2 && selectionStart >= 2 && NSMinX(clip.bounds) == 0
             && !setScroll.hasHorizontalScroller && setScroll.horizontalScrollElasticity == NSScrollElasticityNone
             && (nameEnd < 0 || (nameStart >= selectionStart + 4 && nameEnd <= selectionEnd - 4
                                 && fabs((nameStart - selectionStart) - (selectionEnd - nameEnd)) <= 1));
    if (fits)
        return 0;
    printf("FAIL %s: the names do not fit the visible list (table %.0f, column %.0f, rows to %.0f, selection %.0f–%.0f, name %.0f–%.0f, visible %.0f)\n",
           name.UTF8String, NSWidth(sets.frame), column.width, rowEnd, selectionStart, selectionEnd, nameStart, nameEnd, visible);
    return 1;
}

/// The list of sets fits its sidebar as the window opens, then at the smallest, the first and a wide width.
static int CheckSetListFits(TSMultipleReplaceWindowController *window, NSString *name)
{
    int count = CheckSetListFitsNow(window, [name stringByAppendingString:@" as opened"]);
    NSView *content = window.window.contentView;
    NSSplitView *splitView = ((NSSplitViewController *)window.window.contentViewController).splitView;
    CGFloat first = NSWidth(splitView.arrangedSubviews.firstObject.frame);
    for (NSNumber *wanted in @[@160, @(first), @320]) {
        [splitView setPosition:wanted.doubleValue ofDividerAtIndex:0];
        count += CheckSetListFitsNow(window, [NSString stringWithFormat:@"%@ %@", name, wanted]);
    }
    [splitView setPosition:first ofDividerAtIndex:0];
    [content layoutSubtreeIfNeeded];
    return count;
}

/// The window and the options of a set in this language: layout, messages, and images on request.
static void TestLayout(NSString *_Nullable imageDirectory)
{
    NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
    NSURL *directory = TemporaryLibraryDirectory();
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:directory];
    library.usesTrash = NO;
    TSRegexReplacementRule *note = [[TSRegexReplacementRule alloc] initWithFindString:@"\\{\\\\bf\\s+([^}]*)\\}" replaceString:@"\\\\textbf{$1}"
                                                                usesRegularExpression:YES ignoresCase:NO enabled:YES note:TSAdvancedFindLocalized(@"MultipleReplace.Column.Note", @"Note")];
    [library saveSet:Set(@[note, Rule(@"、", @"，", NO, YES), Rule(@"[", @"", YES, YES), Rule(@"。", @"．", NO, NO)]) named:@"Typography" error:NULL];
    [library saveSet:Set(@[Rule(@"a", @"b", NO, YES)]) named:@"Letters" error:NULL];
    [library saveSet:Set(@[]) named:@"No Rules" error:NULL];
    TSMultipleReplaceWindowController *window = [[TSMultipleReplaceWindowController alloc] initWithFindController:MakeController(NULL) library:library];
    [window selectSetNamed:@"Typography"];
    [window updateButtons];
    // As the window opens, before the sidebar is ever resized
    failures += CheckSetListFitsNow(window, [language stringByAppendingString:@" sidebar as opened"]);
    NSView *content = window.window.contentView;
    NSView *options = [window makeOptionsView];
    [content layoutSubtreeIfNeeded];
    [options layoutSubtreeIfNeeded];
    [options setFrameSize:options.fittingSize];
    failures += CheckLayoutInset(content, [language stringByAppendingString:@" window"], 0);
    failures += CheckLayoutInset(options, [language stringByAppendingString:@" set options"], 16);
    failures += CheckCellsCentered(window.ruleTable.tableView, [language stringByAppendingString:@" rules"]);
    TSListBottomBar *setBar = (TSListBottomBar *)window.removeSetButton.superview.superview;
    Check([setBar isKindOfClass:[TSListBottomBar class]] && setBar.removeButton == window.removeSetButton, [language stringByAppendingString:@" the sets have the bar under a list"]);
    NSScrollView *setScroll = (NSScrollView *)setBar.superview.subviews.firstObject;
    failures += CheckSetListFits(window, [language stringByAppendingString:@" sidebar"]);
    failures += CheckCellsCentered((NSTableView *)setScroll.documentView, [language stringByAppendingString:@" sets"]);
    failures += CheckSameHeight(@[setBar.addButton, setBar.removeButton, setBar.actionsButton], 2, [language stringByAppendingString:@" sidebar buttons"]);
    failures += CheckSameHeight(@[window.ruleButtons, window.optionsButton], 1, [language stringByAppendingString:@" ＋|− and options"]);
    NSMutableArray<NSView *> *bottom = [NSMutableArray array];
    NSMutableArray<NSView *> *pendingViews = [content.subviews mutableCopy];
    while (pendingViews.count) {
        NSView *v = pendingViews.lastObject;
        [pendingViews removeLastObject];
        if (![v isKindOfClass:[NSComboButton class]])
            [pendingViews addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSControl class]] && (((NSControl *)v).action == @selector(highlight:) || ((NSControl *)v).action == @selector(replaceAll:)))
            [bottom addObject:v];
    }
    Check(bottom.count == 2, [language stringByAppendingString:@" Highlight All and Replace All are found"]);
    failures += CheckSameHeight(bottom, 0.5, [language stringByAppendingString:@" Highlight All and Replace All"]);
    // The bottom row: nothing on the left, the actions at the right edge of the table.
    NSView *ruleScroll = window.ruleTable.tableView.enclosingScrollView;
    NSRect tableFrame = [ruleScroll convertRect:ruleScroll.bounds toView:content];
    NSView *actionRow = bottom.firstObject.superview; // in selection, Highlight All and Replace All
    NSRect actionsFrame = [actionRow convertRect:actionRow.bounds toView:content];
    Check(fabs(NSMaxX(actionsFrame) - NSMaxX(tableFrame)) <= 1 && NSMinX(actionsFrame) > NSMinX(tableFrame) + 40,
          [NSString stringWithFormat:@"%@ the actions are at the right of the bottom row (%.0f–%.0f, table %.0f–%.0f)", language,
           NSMinX(actionsFrame), NSMaxX(actionsFrame), NSMinX(tableFrame), NSMaxX(tableFrame)]);
    // The smallest window, with the longest messages it shows
    NSRect old = window.window.frame;
    [window.window setContentSize:window.window.contentMinSize];
    [content layoutSubtreeIfNeeded];
    failures += CheckLayoutInset(content, [language stringByAppendingString:@" smallest window"], 0);
    NSArray<NSString *> *messages = @[
        [NSString stringWithFormat:TSAdvancedFindLocalized(@"MultipleReplace.Problem", @"Rule %lu is skipped: %@"), 12UL,
            [NSBundle.mainBundle localizedStringForKey:@"The find string is empty." value:@"The find string is empty." table:@"AdvancedFindEngine"]],
        [[NSString stringWithFormat:TSAdvancedFindLocalized(@"AdvancedFind.Replaced", @"%lu replaced"), 12345UL] stringByAppendingFormat:@" %@",
            [NSString stringWithFormat:TSAdvancedFindLocalized(@"MultipleReplace.SkippedRules", @"(rule %@ skipped; see ⚠︎)"), @"3, 7, 12"]],
        [NSString stringWithFormat:TSAdvancedFindLocalized(@"MultipleReplace.NameTaken", @"A set named “%@” already exists."), @"Typography"],
        [NSString stringWithFormat:TSAdvancedFindLocalized(@"MultipleReplace.BadName", @"“%@” cannot be the name of a set."), @"a/b"],
        [NSString stringWithFormat:TSAdvancedFindLocalized(@"MultipleReplace.NotText", @"“%@” is not UTF-8 text."), @"rules.txt"]];
    for (NSString *message in messages) {
        window.statusField.stringValue = message;
        [content layoutSubtreeIfNeeded];
        failures += CheckLabelFits(window.statusField, [language stringByAppendingString:@" window message"]);
    }
    window.statusField.stringValue = @"";
    [window.window setFrame:old display:NO];
    [content layoutSubtreeIfNeeded];
    // The table's headers are not cut
    for (NSTableColumn *column in window.ruleTable.tableView.tableColumns)
        Check(column.title.length == 0 || column.headerCell.cellSize.width <= column.width + 0.5, [NSString stringWithFormat:@"%@ header %@ fits", language, column.title]);
    // The bundled samples, written into a new folder in this language: both are listed under their names, and the
    // larger one (over a thousand rules) is shown at once, with its notes, and laid out as any set.
    NSURL *samplesDirectory = TemporaryLibraryDirectory();
    TSMultipleReplaceLibrary *samplesLibrary = [[TSMultipleReplaceLibrary alloc] initWithDirectory:samplesDirectory];
    samplesLibrary.usesTrash = NO;
    samplesLibrary.samplesDirectory = [NSBundle.mainBundle URLForResource:@"MultipleReplaceSamples" withExtension:nil];
    NSString *toMacros = [NSBundle.mainBundle localizedStringForKey:@"UnicodeToAjmacros" value:nil table:@"MultipleReplaceSamples"];
    NSString *toCharacters = [NSBundle.mainBundle localizedStringForKey:@"AjmacrosToUnicode" value:nil table:@"MultipleReplaceSamples"];
    NSDate *start = NSDate.date;
    TSMultipleReplaceWindowController *samples = [[TSMultipleReplaceWindowController alloc] initWithFindController:MakeController(NULL) library:samplesLibrary];
    [samples selectSetNamed:toMacros];
    failures += CheckSetListFitsNow(samples, [language stringByAppendingString:@" sidebar with the samples as opened"]);
    NSView *samplesContent = samples.window.contentView;
    [samplesContent layoutSubtreeIfNeeded];
    [samples.ruleTable.tableView displayIfNeeded];
    NSTimeInterval shown = -start.timeIntervalSinceNow;
    Check(samples.ruleTable.set.rules.count > 1000 && samples.ruleTable.tableView.numberOfRows == (NSInteger)samples.ruleTable.set.rules.count,
          [language stringByAppendingString:@" the sample → ajmacros is listed with all its rules"]);
    Check([samplesLibrary.setNames isEqualToArray:[@[toMacros, toCharacters] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]],
          [NSString stringWithFormat:@"%@ the samples are the sets, under their names (%@)", language, [samplesLibrary.setNames componentsJoinedByString:@", "]]);
    Check([samples.ruleTable.set.rules.firstObject.note isEqualToString:[NSBundle.mainBundle localizedStringForKey:@"Circled numbers (end of line)" value:nil table:@"MultipleReplaceSamples"]],
          [language stringByAppendingString:@" the notes of the samples are translated"]);
    Check(shown < 3, [NSString stringWithFormat:@"%@ the sample opens in %.2f s", language, shown]);
    failures += CheckLayoutInset(samplesContent, [language stringByAppendingString:@" window with the samples"], 0);
    // At the first size, the notes of the samples have room (the note column takes what the others leave).
    NSTableColumn *noteColumn = samples.ruleTable.tableView.tableColumns.lastObject;
    Check(noteColumn.width >= 100, [NSString stringWithFormat:@"%@ the notes have room at the first size (%.0f)", language, noteColumn.width]);
    NSTextField *noteField = TSTextFieldIn([samples.ruleTable.tableView viewAtColumn:samples.ruleTable.tableView.numberOfColumns - 1 row:0 makeIfNecessary:YES]);
    Check([noteField isKindOfClass:[NSTextField class]] && noteField.allowsExpansionToolTips, [language stringByAppendingString:@" a cut note shows in a tool tip"]);
    // The list of sets gives the names its whole width; a name that is still too long shows in full in a tool tip.
    NSTableView *setList = nil;
    NSMutableArray<NSView *> *pending = [samplesContent.subviews mutableCopy];
    while (pending.count) {
        NSView *v = pending.lastObject;
        [pending removeLastObject];
        [pending addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSTableView class]] && v != samples.ruleTable.tableView)
            setList = (NSTableView *)v;
    }
    failures += CheckSetListFits(samples, [language stringByAppendingString:@" sidebar with the samples"]);
    NSTableColumn *nameColumn = setList.tableColumns.firstObject;
    Check(setList && nameColumn.width >= NSWidth(setList.enclosingScrollView.contentView.bounds) - 2 * setList.intercellSpacing.width - 1,
          [NSString stringWithFormat:@"%@ the names take the width of the list (%.0f of %.0f)", language, nameColumn.width, NSWidth(setList.enclosingScrollView.contentView.bounds)]);
    for (NSInteger row = 0; row < setList.numberOfRows; row++) {
        NSTextField *field = TSTextFieldIn([setList viewAtColumn:0 row:row makeIfNecessary:YES]);
        Check([field isKindOfClass:[NSTextField class]] && field.allowsExpansionToolTips, [language stringByAppendingString:@" a long name shows in a tool tip"]);
        Check(field.cell.cellSize.width <= NSWidth(field.frame) + 0.5, [NSString stringWithFormat:@"%@ the name of the sample “%@” fits in the list (%.0f of %.0f)",
                                                                       language, field.stringValue, field.cell.cellSize.width, NSWidth(field.frame)]);
    }
    if (imageDirectory) {
        [NSFileManager.defaultManager createDirectoryAtPath:(NSString *_Nonnull)imageDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
        TSMultipleReplaceWindowController *noRules = [[TSMultipleReplaceWindowController alloc] initWithFindController:MakeController(NULL) library:library];
        [noRules selectSetNamed:@"No Rules"];
        [noRules updateButtons];
        NSURL *emptyDirectory = TemporaryLibraryDirectory();
        TSMultipleReplaceWindowController *empty = [[TSMultipleReplaceWindowController alloc] initWithFindController:MakeController(NULL)
                                                                                                             library:[[TSMultipleReplaceLibrary alloc] initWithDirectory:emptyDirectory]];
        [empty updateButtons];
        for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            NSAppearance *appearance = [NSAppearance appearanceNamed:name];
            NSString *tag = [name isEqualToString:NSAppearanceNameAqua] ? @"light" : @"dark";
            window.window.appearance = appearance;
            options.appearance = appearance;
            empty.window.appearance = appearance;
            samples.window.appearance = appearance;
            noRules.window.appearance = appearance;
            NSString *base = [(NSString *_Nonnull)imageDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@", language, tag]];
            Check(WritePNG(content, appearance, [base stringByAppendingString:@"-multiple-replace.png"])
                  && WritePNG(options, appearance, [base stringByAppendingString:@"-set-options.png"])
                  && WritePNG((NSView *_Nonnull)empty.window.contentView, appearance, [base stringByAppendingString:@"-multiple-replace-empty.png"])
                  && WritePNG((NSView *_Nonnull)noRules.window.contentView, appearance, [base stringByAppendingString:@"-multiple-replace-norules.png"])
                  && WritePNG(samplesContent, appearance, [base stringByAppendingString:@"-multiple-replace-samples.png"])
                  // With its title bar (the window's frame view), to compare with the macro editor's (Tests/MacroShortcutLayout.m).
                  && WritePNG((NSView *_Nonnull)content.superview, appearance, [base stringByAppendingString:@"-multiple-replace-window.png"]), @"images written");
        }
    }
    [NSFileManager.defaultManager removeItemAtURL:directory.URLByDeletingLastPathComponent error:NULL];
    [NSFileManager.defaultManager removeItemAtURL:samplesDirectory.URLByDeletingLastPathComponent error:NULL];
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own.
        NSSetUncaughtExceptionHandler(FailOnException);
        NSString *mode = argc > 1 ? @(argv[1]) : @"all";
        NSString *images = argc > 2 && argv[2][0] != '-' ? @(argv[2]) : nil; // not the -AppleLanguages that follows
        if ([mode isEqualToString:@"behavior"]) {
            NSURL *directory = TemporaryLibraryDirectory();
            TestLibrary(directory);
            [NSFileManager.defaultManager removeItemAtURL:directory.URLByDeletingLastPathComponent error:NULL];
            TestApplying();
            TestHeaders();
            TestRuleTable();
            TestOptionsForm();
            NSURL *windowDirectory = TemporaryLibraryDirectory();
            TestWindow(windowDirectory);
            [NSFileManager.defaultManager removeItemAtURL:windowDirectory.URLByDeletingLastPathComponent error:NULL];
            TestEmptyWindow();
            TestOgreKitMenu();
            TestMenu();
        } else {
            TestLayout(images);
        }
        if (failures)
            return 1;
        printf("PASS %s (%s)\n", mode.UTF8String, (NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en").UTF8String);
    }
    return 0;
}
