// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSAdvancedFindPanelController+Private.h"
#import "TSRegexFindPattern.h"
#import "TSAdvancedFindTextView.h"

@implementation TSAdvancedFindFieldView

- (TSAdvancedFindPanelController *)panelController
{
    id controller = self.window.windowController;
    return [controller isKindOfClass:[TSAdvancedFindPanelController class]] ? controller : nil;
}

- (void)performFindPanelAction:(id)sender
{
    TSAdvancedFindPanelController *controller = [self panelController];
    if (controller)
        [controller performFindMenuAction:sender];
    else
        [super performFindPanelAction:sender];
}

- (void)performTextFinderAction:(id)sender
{
    [self performFindPanelAction:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    TSAdvancedFindPanelController *controller = [self panelController];
    if (controller && (item.action == @selector(performFindPanelAction:) || item.action == @selector(performTextFinderAction:)))
        return [controller validateFindMenuItem:item];
    return [super validateMenuItem:item];
}

- (BOOL)resignFirstResponder
{
    BOOL resigned = [super resignFirstResponder];
    if (resigned)
        self.box.focused = NO;
    return resigned;
}
/// In the panel, Tab and Shift-Tab go to and fro between the two fields. Control-Tab reaches the other controls.
- (nullable TSAdvancedFindFieldView *)otherField
{
    TSAdvancedFindPanelController *controller = [self panelController];
    return self == controller.findFieldView ? controller.replaceFieldView : controller.findFieldView;
}
- (void)insertTab:(id)sender
{
    TSAdvancedFindFieldView *other = [self otherField];
    if (other)
        [self.window makeFirstResponder:other];
    else
        [self.window selectNextKeyView:self];
}
- (void)insertBacktab:(id)sender
{
    TSAdvancedFindFieldView *other = [self otherField];
    if (other)
        [self.window makeFirstResponder:other];
    else
        [self.window selectPreviousKeyView:self];
}
- (void)insertTabIgnoringFieldEditor:(id)sender { [self insertText:@"\t" replacementRange:self.selectedRange]; }
- (void)insertNewlineIgnoringFieldEditor:(id)sender { [self insertText:@"\n" replacementRange:self.selectedRange]; }
- (void)insertNewline:(id)sender { [NSApp sendAction:@selector(advancedFindNext:) to:self.window.windowController from:self]; }
- (BOOL)becomeFirstResponder
{
    BOOL accepted = [super becomeFirstResponder];
    if (accepted) {
        [self selectAll:nil];
        self.box.focused = YES;
    }
    return accepted;
}
@end


@implementation TSAdvancedFindPanelController

static TSAdvancedFindPanelController *TSSharedPanelController;

+ (TSAdvancedFindPanelController *)sharedPanelController
{
    if (!TSSharedPanelController)
        TSSharedPanelController = [[TSAdvancedFindPanelController alloc] initWithFindController:TSAdvancedFindController.sharedController];
    return TSSharedPanelController;
}

+ (BOOL)hasSharedPanelController
{
    return TSSharedPanelController != nil;
}

- (instancetype)initWithFindController:(TSAdvancedFindController *)findController
{
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 600, 300)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                                  backing:NSBackingStoreBuffered defer:YES];
    panel.title = TSLocalized(@"AdvancedFind.Title", @"Find and Replace");
    panel.hidesOnDeactivate = YES;
    panel.becomesKeyOnlyIfNeeded = NO;
    panel.contentMinSize = NSMakeSize(560, 250);
    if (!(self = [super initWithWindow:panel]))
        return nil;
    _findController = findController;
    _showsResults = YES;
    _resultsHeight = 260;
    // A utility panel floats when it is made. This one stays among the document windows, as the OgreKit panel did,
    // so a click in the source puts it behind, unless -updateWindowLevel says that it floats.
    [self updateWindowLevel];
    [self buildContent];
    [panel center];
    self.windowFrameAutosaveName = @"AdvancedFindPanel"; // "NSWindow Frame AdvancedFindPanel", kept by the profiles
    __weak typeof(self) weakSelf = self;
    // Results ("3 of 12", "Not found") go into the find field, errors to the message line below the options.
    findController.statusHandler = ^(NSString *message, BOOL isError) {
        if (isError)
            [weakSelf showStatus:message color:NSColor.systemRedColor];
        else
            weakSelf.findBox.statusLabel.stringValue = message;
    };
    findController.showPanelHandler = ^(BOOL replacing) { [weakSelf showPanelSelectingReplaceField:replacing]; };
    findController.hidePanelHandler = ^{ [weakSelf.window orderOut:nil]; };
    findController.stringsChangedHandler = ^{ [weakSelf loadStrings]; };
    findController.findAllHandler = ^(TSAdvancedFindResults *results, NSTextView *textView) { [weakSelf showResults:results textView:textView]; };
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidBecomeActive:) name:NSApplicationDidBecomeActiveNotification object:nil];
    // The window of the TeX sources of a root shares the strings and options: what is typed there shows here.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(settingsDidChange:) name:TSAdvancedFindSettingsDidChangeNotification
                                             object:findController.settings];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationWillTerminate:) name:NSApplicationWillTerminateNotification object:nil];
    // A long action starts or ends: every button is gray meanwhile, since every action is refused.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidUpdate:) name:TSAdvancedFindTaskDidChangeNotification object:findController];
    // After every event, as menu items are: the target may have changed (another window) or become read-only.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidUpdate:) name:NSApplicationDidUpdateNotification object:nil];
    return self;
}

- (void)dealloc
{
    [self tearDownFieldColoring];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark Building

- (TSAdvancedFindFieldView *)makeField
{
    TSAdvancedFindFieldView *field = [[TSAdvancedFindFieldView alloc] initWithFrame:NSMakeRect(0, 0, 400, 40)];
    field.richText = NO;
    field.importsGraphics = NO;
    field.allowsUndo = YES;
    field.automaticQuoteSubstitutionEnabled = NO;
    field.automaticDashSubstitutionEnabled = NO;
    field.automaticTextReplacementEnabled = NO;
    field.automaticSpellingCorrectionEnabled = NO;
    field.continuousSpellCheckingEnabled = NO;
    field.textContainerInset = NSMakeSize(0, 4);
    field.verticallyResizable = YES;
    field.horizontallyResizable = NO;
    field.autoresizingMask = NSViewWidthSizable;
    field.textContainer.widthTracksTextView = YES;
    field.delegate = self;
    return field;
}

- (TSAdvancedFindInputBox *)boxForField:(TSAdvancedFindFieldView *)field symbol:(NSString *)symbol tag:(NSInteger)tag
{
    TSAdvancedFindInputBox *box = [[TSAdvancedFindInputBox alloc] initWithTextView:field symbolName:symbol
                                                                     historyTitle:TSLocalized(@"AdvancedFind.History", @"Recent Strings")];
    box.historyButton.target = self;
    box.historyButton.action = @selector(showHistory:);
    box.historyButton.tag = tag;
    field.box = box;
    return box;
}

- (NSButton *)checkBox:(NSString *)key english:(NSString *)english
{
    return [NSButton checkboxWithTitle:TSLocalized(key, english) target:self action:@selector(optionChanged:)];
}

- (NSButton *)button:(NSString *)key english:(NSString *)english action:(SEL)action
{
    return [NSButton buttonWithTitle:TSLocalized(key, english) target:self action:action];
}

/// The options in daily use, small and close under the fields, as in CotEditor; the rest behind "…" on the right.
- (NSView *)makeOptionsRow
{
    self.regexBox = [self checkBox:@"AdvancedFind.RegularExpression" english:@"Regular expression"];
    self.ignoreCaseBox = [self checkBox:@"AdvancedFind.IgnoreCase" english:@"Ignore case"];
    self.inSelectionBox = [self checkBox:@"AdvancedFind.InSelection" english:@"In selection"];
    for (NSButton *box in @[self.regexBox, self.ignoreCaseBox, self.inSelectionBox]) {
        box.controlSize = NSControlSizeSmall;
        box.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    }
    NSImage *moreImage = [NSImage imageWithSystemSymbolName:@"ellipsis.circle" accessibilityDescription:TSLocalized(@"AdvancedFind.MoreOptions", @"More Options")] ?: [NSImage new];
    NSButton *more = [NSButton buttonWithImage:moreImage target:self action:@selector(showOptions:)];
    more.controlSize = NSControlSizeSmall;
    more.toolTip = TSLocalized(@"AdvancedFind.MoreOptions", @"More Options");
    // The cheat sheet's "?" right after "Regular expression"
    self.cheatSheetButton = [NSButton buttonWithTitle:@"" target:self action:@selector(showCheatSheet:)];
    self.cheatSheetButton.bezelStyle = NSBezelStyleHelpButton;
    self.cheatSheetButton.controlSize = NSControlSizeMini;
    self.cheatSheetButton.toolTip = TSLocalized(@"AdvancedFind.CheatSheetTip", @"Show the regular expression reference");
    self.cheatSheetButton.accessibilityLabel = TSLocalized(@"AdvancedFind.Cheat.Title", @"Regular Expression Reference");
    NSStackView *regex = [NSStackView stackViewWithViews:@[self.regexBox, self.cheatSheetButton]];
    regex.spacing = 4;
    regex.alignment = NSLayoutAttributeCenterY;
    [regex setHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *row = [NSStackView stackViewWithViews:@[regex, self.ignoreCaseBox, self.inSelectionBox]];
    row.spacing = 16;
    [row addView:more inGravity:NSStackViewGravityTrailing];
    return row;
}

/// As in CotEditor: the actions on all matches on the left, those on the current match on the right, ending with
/// previous / next. A button with ▾ has more actions of its kind: Highlight All and Select All under Find All, with
/// Remove Highlights after them (also in the Find menu, ⌃⇧⌘H), Replace (without finding on) under
/// Replace & Find. Return in the find field is "Next".
- (NSView *)makeButtonRow
{
    NSMenu *allMenu = [[NSMenu alloc] initWithTitle:@""];
    [allMenu addItemWithTitle:TSLocalized(@"AdvancedFind.HighlightAll", @"Highlight All") action:@selector(advancedHighlight:) keyEquivalent:@""].target = self;
    [allMenu addItemWithTitle:TSLocalized(@"AdvancedFind.SelectAll", @"Select All") action:@selector(advancedSelectAll:) keyEquivalent:@""].target = self;
    [allMenu addItem:NSMenuItem.separatorItem];
    [allMenu addItemWithTitle:TSLocalized(@"AdvancedFind.Unhighlight", @"Remove Highlights") action:@selector(advancedUnhighlight:) keyEquivalent:@""].target = self;
    // The window of the TeX sources of the main window's root (spec §2.7.1); its title is set when it is validated.
    [allMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem *texRoot = [allMenu addItemWithTitle:TSLocalized(@"TeXRootSearch.Menu.FindSameRoot", @"Find in TeX Sources with the Same TEX root…")
                                             action:@selector(showTeXRootSearch:) keyEquivalent:@""];
    texRoot.identifier = @"TSTeXRootSearch.panelItem";
    texRoot.target = TSAdvancedFindController.texRootSearchTarget;
    allMenu.delegate = self;
    NSComboButton *findAll = [NSComboButton comboButtonWithTitle:TSLocalized(@"AdvancedFind.FindAll", @"Find All") menu:allMenu
                                                          target:self action:@selector(advancedFindAll:)];
    findAll.toolTip = TSLocalized(@"AdvancedFind.FindAllTip", @"Find and list all matches.");
    NSButton *replaceAll = [self button:@"AdvancedFind.ReplaceAll" english:@"Replace All" action:@selector(advancedReplaceAll:)];
    NSMenu *replaceMenu = [[NSMenu alloc] initWithTitle:@""];
    [replaceMenu addItemWithTitle:TSLocalized(@"AdvancedFind.Replace", @"Replace") action:@selector(advancedReplace:) keyEquivalent:@""].target = self;
    NSComboButton *replace = [NSComboButton comboButtonWithTitle:TSLocalized(@"AdvancedFind.ReplaceAndFind", @"Replace & Find") menu:replaceMenu
                                                          target:self action:@selector(advancedReplaceAndFind:)];
    replace.toolTip = TSLocalized(@"AdvancedFind.ReplaceAndFindTip", @"Replace the selection, then find the next match.");
    NSImage *left = [NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:TSLocalized(@"AdvancedFind.Previous", @"Previous")] ?: [NSImage new];
    NSImage *right = [NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:TSLocalized(@"AdvancedFind.Next", @"Next")] ?: [NSImage new];
    NSSegmentedControl *previousNext = [NSSegmentedControl segmentedControlWithImages:@[left, right] trackingMode:NSSegmentSwitchTrackingMomentary
                                                                               target:self action:@selector(previousOrNext:)];
    [previousNext setToolTip:TSLocalized(@"AdvancedFind.Previous", @"Previous") forSegment:0];
    [previousNext setToolTip:TSLocalized(@"AdvancedFind.Next", @"Next") forSegment:1];
    [previousNext setWidth:36 forSegment:0];
    [previousNext setWidth:36 forSegment:1];
    self.buttons = @[findAll, replaceAll, replace, previousNext];
    // Not in `buttons`, which follow the target text view: the window opens whatever the target is.
    self.multipleReplaceButton = [self button:@"AdvancedFind.MultipleReplace" english:@"Multiple Replace…" action:@selector(showMultipleReplace:)];
    NSStackView *row = [NSStackView stackViewWithViews:@[findAll, replaceAll, self.multipleReplaceButton]];
    row.spacing = 12;
    for (NSView *view in @[replace, previousNext])
        [row addView:view inGravity:NSStackViewGravityTrailing];
    return row;
}

/// The Find All menu: the item of the TeX sources goes to the window's opener, which the application sets.
- (void)menuNeedsUpdate:(NSMenu *)menu
{
    for (NSMenuItem *item in menu.itemArray)
        if (item.action == @selector(showTeXRootSearch:))
            item.target = TSAdvancedFindController.texRootSearchTarget;
}

- (void)buildContent
{
    self.findFieldView = [self makeField];
    self.replaceFieldView = [self makeField];
    self.findBox = [self boxForField:self.findFieldView symbol:@"magnifyingglass" tag:0];
    self.replaceBox = [self boxForField:self.replaceFieldView symbol:@"pencil" tag:1];
    [self setUpFieldColoring];
    self.findBox.textView.accessibilityLabel = TSLocalized(@"AdvancedFind.FindLabel", @"Find:");
    self.replaceBox.textView.accessibilityLabel = TSLocalized(@"AdvancedFind.ReplaceLabel", @"Replace:");

    NSView *options = [self makeOptionsRow];
    NSView *buttons = [self makeButtonRow];
    self.status = [NSTextField labelWithString:@""];
    self.status.textColor = NSColor.secondaryLabelColor;
    self.status.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    self.status.lineBreakMode = NSLineBreakByTruncatingTail;
    self.status.selectable = YES;
    [self.status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.resultsView = [[TSAdvancedFindResultsView alloc] initWithSettings:self.findController.settings];
    self.resultsView.hidden = YES;
    __weak typeof(self) weakSelf = self;
    self.resultsView.closeHandler = ^{ [weakSelf hideResults]; };
    self.resultsView.matchShownHandler = ^(NSTextView *textView, TSAdvancedFindResults *results, TSAdvancedFindResultItem *item) {
        // Replace goes to the text view of the row, not to the document used last.
        [TSAdvancedFindController noteChosenTextView:textView];
        [weakSelf.findController noteItem:item ofResults:results inTextView:textView];
    };

    // The two fields take the room the window grows by, in equal shares; the rows below keep their size.
    // The list of all matches, when shown, runs from edge to edge and takes the room instead (+Results).
    NSStackView *content = [NSStackView stackViewWithViews:@[self.findBox, self.replaceBox, options, self.resultsView, buttons]];
    content.orientation = NSUserInterfaceLayoutOrientationVertical;
    content.alignment = NSLayoutAttributeCenterX;
    content.distribution = NSStackViewDistributionFill;
    content.spacing = 10;
    content.edgeInsets = NSEdgeInsetsMake(20, 0, 20, 0);
    // The options sit close under the fields, as in CotEditor.
    [content setCustomSpacing:5 afterView:self.replaceBox];
    [content setCustomSpacing:20 afterView:options];
    [content setCustomSpacing:0 afterView:self.resultsView]; // the list has its own room above the buttons
    for (NSView *view in @[self.findBox, self.replaceBox, options, self.resultsView, buttons]) {
        [view.widthAnchor constraintEqualToAnchor:content.widthAnchor constant:view == self.resultsView ? 0 : -40].active = YES;
        if (view != self.findBox && view != self.replaceBox && view != self.resultsView)
            [view setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    }
    [self.findBox.heightAnchor constraintEqualToAnchor:self.replaceBox.heightAnchor].active = YES;
    // Errors and notes on the pattern go into the room under the options: an empty line takes no room of its own.
    self.status.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:self.status];
    [NSLayoutConstraint activateConstraints:@[
        [self.status.topAnchor constraintEqualToAnchor:options.bottomAnchor constant:3],
        [self.status.leadingAnchor constraintEqualToAnchor:options.leadingAnchor],
        [self.status.trailingAnchor constraintLessThanOrEqualToAnchor:options.trailingAnchor],
    ]];
    self.window.contentView = content;
    self.window.contentMinSize = NSMakeSize(MAX(560, content.fittingSize.width), 250);
    // The row of buttons can be wider than the first size in some languages: start at the smallest size then.
    NSSize size = self.window.contentLayoutRect.size;
    if (size.width < self.window.contentMinSize.width)
        [self.window setContentSize:NSMakeSize(self.window.contentMinSize.width, size.height)];
    self.window.initialFirstResponder = self.findFieldView;
    self.window.autorecalculatesKeyViewLoop = YES;
}

#pragma mark State

- (NSTextView *)findField { return self.findFieldView; }
- (NSTextView *)replaceField { return self.replaceFieldView; }
- (NSTextField *)statusField { return self.status; }
- (NSArray<NSButton *> *)optionBoxes { return @[self.regexBox, self.ignoreCaseBox, self.inSelectionBox]; }

- (void)showStatus:(NSString *)message color:(nullable NSColor *)color
{
    self.status.stringValue = message;
    self.status.toolTip = message.length > 0 ? message : nil; // the line may be cut
    self.status.textColor = color ?: NSColor.secondaryLabelColor;
}

- (void)reloadFromSettings
{
    [self loadStrings];
    [self loadOptions];
}

- (void)loadStrings
{
    if (![self.findFieldView.string isEqualToString:self.findController.settings.findString])
        self.findFieldView.string = self.findController.settings.findString;
    if (![self.replaceFieldView.string isEqualToString:self.findController.settings.replaceString])
        self.replaceFieldView.string = self.findController.settings.replaceString;
    [self.findBox textDidChange];
    [self.replaceBox textDidChange];
    [self validatePattern];
}

- (void)loadOptions
{
    TSAdvancedFindSettings *settings = self.findController.settings;
    self.regexBox.state = (settings.options & TSRegexFindRegularExpression) ? NSControlStateValueOn : NSControlStateValueOff;
    self.ignoreCaseBox.state = (settings.options & TSRegexFindIgnoreCase) ? NSControlStateValueOn : NSControlStateValueOff;
    self.wrapBox.state = settings.wraps ? NSControlStateValueOn : NSControlStateValueOff;
    self.inSelectionBox.state = settings.inSelection ? NSControlStateValueOn : NSControlStateValueOff;
    // An open options popover shows the options too (a recent search may have changed them all).
    [self.optionsForm reloadTextualOptions:settings.options regularExpressionOptions:settings.options replacementSyntax:settings.replacementSyntax];
    [self updateModeControls];
    [self validatePattern];
    [self updateCheatSheet];
}

- (void)showPanel
{
    [self showPanelSelectingReplaceField:NO];
}

- (void)showPanelSelectingReplaceField:(BOOL)replacing
{
    [self.findController.settings reloadFindStringFromPasteboard];
    [self reloadFromSettings];
    [self updateWindowLevel];
    [self showWindow:nil];
    [self.window makeFirstResponder:nil];
    [self.window makeFirstResponder:replacing ? self.replaceFieldView : self.findFieldView];
}

/// The panel floats above the document windows with "Keep the Advanced Find panel on top" of Settings, and while
/// its target is in a floating panel (the Experiment source), which would cover it otherwise.
- (void)updateWindowLevel
{
    NSPanel *panel = (NSPanel *)self.window;
    BOOL floats = self.findController.settings.panelFloats || TSAdvancedFindController.targetTextView.window.level > NSNormalWindowLevel;
    if (panel.isFloatingPanel != floats)
        panel.floatingPanel = floats;
}

/// Only while the panel is shown: showing it reads the settings anyway.
- (void)settingsDidChange:(NSNotification *)notification
{
    if (!self.window.isVisible)
        return;
    [self loadStrings];
    [self loadOptions];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    if (!self.window.isVisible)
        return;
    [self.findController.settings reloadFindStringFromPasteboard];
    [self loadStrings];
}

/// The line under the options: the engine's error on the find pattern first, then the first mark of the fields'
/// coloring (an error in red, what OgreKit reads otherwise in orange) and how many more there are.
- (void)validatePattern
{
    [self updateFieldScanners];
    TSAdvancedFindSettings *settings = self.findController.settings;
    NSString *message = @"";
    NSColor *color = nil;
    NSError *error = nil;
    if ((settings.options & TSRegexFindRegularExpression) && settings.findString.length > 0
        && ![[TSRegexFindPattern alloc] initWithFindString:settings.findString options:settings.options error:&error]) {
        message = error.localizedDescription;
        color = NSColor.systemRedColor;
    }
    NSArray<TSSyntaxDiagnostic *> *diagnostics = [self fieldDiagnostics];
    if (diagnostics.count > 0) {
        TSSyntaxDiagnostic *first = diagnostics.firstObject;
        NSString *mark = first.message;
        if (diagnostics.count > 1) {
            NSString *format = TSLocalized(@"AdvancedFind.MoreMarks", @"(%lu more)");
            mark = [mark stringByAppendingFormat:@" %@", [NSString stringWithFormat:format, (unsigned long)diagnostics.count - 1]];
        }
        message = message.length > 0 ? [NSString stringWithFormat:@"%@ — %@", message, mark] : mark;
        color = color ?: (first.role == TSSyntaxRoleInvalid ? NSColor.systemRedColor : NSColor.systemOrangeColor);
    }
    if (message.length > 0 || self.status.stringValue.length > 0)
        [self showStatus:message color:color];
}

- (void)optionChanged:(NSControl *)sender
{
    TSAdvancedFindSettings *settings = self.findController.settings;
    TSRegexFindOptions options = settings.options;
    BOOL on = [sender isKindOfClass:[NSButton class]] && ((NSButton *)sender).state == NSControlStateValueOn;
    if (sender == self.regexBox)
        options = on ? options | TSRegexFindRegularExpression : options & ~TSRegexFindRegularExpression;
    else if (sender == self.ignoreCaseBox)
        options = on ? options | TSRegexFindIgnoreCase : options & ~TSRegexFindIgnoreCase;
    else if (sender == self.wrapBox)
        settings.wraps = on;
    else if (sender == self.inSelectionBox)
        settings.inSelection = on;
    else if ([sender.identifier isEqualToString:@"startsFromTop"])
        settings.startsFromTop = on;
    else if ([sender.identifier isEqualToString:@"closesWhenDone"])
        settings.closesWhenDone = on;
    settings.options = options;
    [self optionsDidChange];
}

- (void)optionsDidChange
{
    [self updateModeControls];
    [self validatePattern];
    [self updateCheatSheet];
}

#pragma mark Text fields

- (void)textDidChange:(NSNotification *)notification
{
    [self.findBox textDidChange];
    [self.replaceBox textDidChange];
    if (notification.object == self.findFieldView) {
        self.findController.settings.findString = self.findFieldView.string;
        self.findBox.statusLabel.stringValue = @""; // the last result no longer applies
        [self validatePattern];
        if ([NSUserDefaults.standardUserDefaults boolForKey:@"IncrementalSearch"]) {
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(incrementalSearch) object:nil];
            [self performSelector:@selector(incrementalSearch) withObject:nil afterDelay:0.2];
        }
    } else if (notification.object == self.replaceFieldView) {
        self.findController.settings.replaceString = self.replaceFieldView.string;
        [self validatePattern]; // the marks of the replace field
    }
}

- (void)incrementalSearch
{
    NSTextView *target = [self targetTextView];
    if (target)
        [self.findController incrementalSearchInTextView:target];
}

@end
