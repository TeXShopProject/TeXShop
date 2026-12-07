// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSMultipleReplaceWindowController.h"
#import "TSAdvancedFindFieldScanners.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSSyntaxTeXScanner.h"
#import "TSAdvancedFindTextView.h"
#import "TSAdvancedFindController+MultipleReplace.h"
#import "TSAdvancedFindOptionsForm.h"
#import "TSAdvancedFindHighlights.h"
#import "TSListBottomBar.h"
#include <sys/stat.h>

#define TSLocalized TSAdvancedFindLocalized

/// Replace All with its ▾ menu (applying the set to the TeX sources of a root): Return presses it, as it did when it was
/// a plain default button.
@interface TSMultipleReplaceComboButton : NSComboButton
@end

@implementation TSMultipleReplaceComboButton

- (BOOL)performKeyEquivalent:(NSEvent *)event
{
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask & ~(NSEventModifierFlagNumericPad | NSEventModifierFlagFunction);
    NSString *key = event.charactersIgnoringModifiers;
    if (self.enabled && !self.hiddenOrHasHiddenAncestor && modifiers == 0 && ([key isEqualToString:@"\r"] || [key isEqualToString:@"\x03"])) {
        [self sendAction:self.action to:self.target];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

@end

@interface TSMultipleReplaceWindowController () <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSUserInterfaceValidations, NSMenuDelegate>
@property (nonatomic, readwrite) TSMultipleReplaceRuleTable *ruleTable;
@property (nonatomic, readwrite, copy, nullable) NSString *selectedSetName;
/// The file the set shown was read from or last saved in (device and inode): a change that could not be saved is
/// saved again only into that file.
@property (nonatomic, copy, nullable) NSData *shownFile;
@property (nonatomic, readwrite) NSTextField *statusField;
@property (nonatomic) NSTableView *setTable;
@property (nonatomic, copy) NSArray<NSString *> *setNames;
/// Set while fitSetColumn changes the sizes it is told about.
@property (nonatomic) BOOL fittingSetColumn;
@property (nonatomic) NSButton *inSelectionBox;
@property (nonatomic, readwrite) NSButton *removeSetButton;
@property (nonatomic, readwrite) NSSegmentedControl *ruleButtons;
@property (nonatomic, readwrite) NSButton *optionsButton;
/// Highlight and Replace All.
@property (nonatomic, copy) NSArray<NSControl *> *actionButtons;
@property (nonatomic, strong, nullable) NSPopover *optionsPopover;
/// Kept while its view is shown: the check boxes target it.
@property (nonatomic, strong, nullable) TSAdvancedFindOptionsForm *optionsForm;
/// The theme of the rules' find and replacement cells, for the window's light or dark appearance.
@property (nonatomic, strong) TSAdvancedFindFieldStyle *fieldStyle;
/// NO when the theme's background is dark and the table light, or the other way round: the theme's colors, made for
/// its own background, are not drawn on the rows, which have the table's.
@property (nonatomic) BOOL cellsTakeThemeColors;
@end

/// A rule's find or replacement text colored as the find panel's fields are, in the theme of `style`: a regular
/// expression rule as the engine reads it, another as the source reads TeX. A disabled rule stays gray. Without
/// `themeColors`, only the marks of errors and of what OgreKit reads otherwise are drawn, in the table's text color.
static NSAttributedString *_Nullable TSMultipleReplaceColoredField(NSString *string, TSRegexReplacementRule *rule, TSMultipleReplaceRuleField field,
                                                                  TSRegexFindOptions options, TSRegexReplacementSyntax syntax,
                                                                  NSDictionary<NSAttributedStringKey, id> *attributes, TSAdvancedFindFieldStyle *style,
                                                                  BOOL themeColors)
{
    if (!rule.enabled)
        return nil;
    TSSyntaxColorScheme *scheme = themeColors ? style.fieldScheme : style.markScheme;
    id<TSSyntaxScanner> scanner;
    if (!rule.usesRegularExpression || !(options & TSRegexFindRegularExpression))
        scanner = [[TSSyntaxTeXScanner alloc] initWithOptions:style.texOptions];
    else if (field == TSMultipleReplaceRuleFieldFind)
        scanner = [[TSAdvancedFindPatternScanner alloc] initWithOptions:options];
    else {
        TSRegexFindPattern *pattern = rule.findString.length > 0 ? [[TSRegexFindPattern alloc] initWithFindString:rule.findString options:options error:NULL] : nil;
        scanner = [[TSAdvancedFindReplacementScanner alloc] initWithSyntax:syntax options:options pattern:pattern];
    }
    return TSAdvancedFindColoredString(string, scanner, scheme, attributes);
}

static void *TSRuleAppearanceContext = &TSRuleAppearanceContext;

/// Wide enough at first for the names of the bundled samples in every language (“ajmacros → Caracteres Unicode”).
static const CGFloat TSSidebarWidth = 240;

/// The file at `url` (its device and inode), or nil when there is none.
static NSData *_Nullable TSFileIdentity(NSURL *url)
{
    struct stat info;
    if (stat(url.fileSystemRepresentation, &info) != 0)
        return nil;
    dev_t device = info.st_dev;
    ino_t inode = info.st_ino;
    NSMutableData *identity = [NSMutableData dataWithBytes:&device length:sizeof device];
    [identity appendBytes:&inode length:sizeof inode];
    return identity;
}

@implementation TSMultipleReplaceWindowController

- (instancetype)initWithFindController:(TSAdvancedFindController *)findController library:(TSMultipleReplaceLibrary *)library
{
    // The sidebar runs up to the top, under the title bar, as in CotEditor and the macOS apps with a sidebar.
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 980, 440)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                                          | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered defer:YES];
    panel.title = TSLocalized(@"MultipleReplace.Title", @"Multiple Replace");
    panel.hidesOnDeactivate = YES;
    panel.becomesKeyOnlyIfNeeded = NO;
    panel.contentMinSize = NSMakeSize(680, 300);
    if (!(self = [super initWithWindow:panel]))
        return nil;
    _findController = findController;
    _library = library;
    // After every event, as menu items are: the target may have changed (another window) or become read-only.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidUpdate:) name:NSApplicationDidUpdateNotification object:nil];
    // A long action starts or ends: Highlight and Replace All are gray meanwhile.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidUpdate:) name:TSAdvancedFindTaskDidChangeNotification object:findController];
    _setNames = @[];
    _ruleTable = [TSMultipleReplaceRuleTable new];
    __weak typeof(self) weakSelf = self;
    _ruleTable.setChangedHandler = ^BOOL(TSRegexMultipleReplace *set) { return [weakSelf saveSet:set]; };
    _ruleTable.saveAgainHandler = ^BOOL { return [weakSelf canSaveAgain]; };
    _ruleTable.fieldStyler = ^NSAttributedString *_Nullable(NSString *string, TSRegexReplacementRule *rule, TSMultipleReplaceRuleField field,
                                                            TSRegexFindOptions options, NSDictionary<NSAttributedStringKey, id> *attributes) {
        TSMultipleReplaceWindowController *controller = weakSelf;
        if (!controller)
            return nil;
        return TSMultipleReplaceColoredField(string, rule, field, options, controller.ruleTable.set.replacementSyntax, attributes, controller.fieldStyle,
                                             controller.cellsTakeThemeColors);
    };
    _fieldStyle = [TSAdvancedFindFieldStyle styleForWindow:panel];
    [self updateCellLook];
    // The cells follow the theme and the light or dark appearance of the application or of the window.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fieldStyleDidChange:) name:TSAdvancedFindFieldStyleDidChangeNotification object:nil];
    [NSApp addObserver:self forKeyPath:@"effectiveAppearance" options:0 context:TSRuleAppearanceContext];
    [panel addObserver:self forKeyPath:@"effectiveAppearance" options:0 context:TSRuleAppearanceContext];
    [self buildContent];
    // The minus button of the rules follows the selection.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(ruleSelectionChanged:) name:NSTableViewSelectionDidChangeNotification
                                             object:_ruleTable.tableView];
    [self reloadSets];
    return self;
}

#pragma mark Building

- (NSScrollView *)scroll:(NSView *)document
{
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    scroll.documentView = document;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    return scroll;
}

- (NSButton *)button:(NSString *)key english:(NSString *)english action:(SEL)action
{
    return [NSButton buttonWithTitle:TSLocalized(key, english) target:self action:action];
}

- (NSView *)stackOf:(NSArray<NSView *> *)views spacing:(CGFloat)spacing
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.spacing = spacing;
    stack.alignment = NSLayoutAttributeCenterY;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}

/// The sets, the whole height of the sidebar, and under them ＋ − and the menu with three dots, without borders.
- (NSViewController *)makeSidebar
{
    self.setTable = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, TSSidebarWidth, 300)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.title = TSLocalized(@"MultipleReplace.Sets", @"Sets");
    // The names take the visible width of the list, never more (fitSetColumn): the list never scrolls sideways
    // and the selection keeps its rounded ends inside the sidebar; a long name ends with "…".
    column.resizingMask = NSTableColumnAutoresizingMask;
    column.minWidth = 40;
    [self.setTable addTableColumn:column];
    self.setTable.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    self.setTable.headerView = nil;
    self.setTable.style = NSTableViewStyleSourceList;
    self.setTable.dataSource = self;
    self.setTable.delegate = self;
    NSScrollView *scroll = [self scroll:self.setTable];
    scroll.contentView.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fitSetColumn) name:NSViewFrameDidChangeNotification
                                             object:scroll.contentView];
    // Loading the sets tiles the table again, wider than the list unless the column is fitted again.
    self.setTable.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fitSetColumn) name:NSViewFrameDidChangeNotification
                                             object:self.setTable];

    // ＋ − and the menu with three dots, as under the macro editor's items.
    TSListBottomBar *bar = [[TSListBottomBar alloc] initWithTarget:self
                                                         addAction:@selector(addSet:) addToolTip:TSLocalized(@"MultipleReplace.AddSet", @"New Set")
                                                      removeAction:@selector(removeSet:) removeToolTip:TSLocalized(@"MultipleReplace.RemoveSet", @"Move the Set to the Trash")
                                                    actionsToolTip:TSLocalized(@"MultipleReplace.SetActions", @"Actions for Sets")];
    NSMenu *actions = bar.actionsButton.menu;
    [actions addItemWithTitle:TSLocalized(@"MultipleReplace.Duplicate", @"Duplicate") action:@selector(duplicateSet:) keyEquivalent:@""].target = self;
    [actions addItemWithTitle:TSLocalized(@"MultipleReplace.Import", @"Import…") action:@selector(importSet:) keyEquivalent:@""].target = self;
    [actions addItemWithTitle:TSLocalized(@"MultipleReplace.Export", @"Export…") action:@selector(exportSet:) keyEquivalent:@""].target = self;
    [actions addItem:NSMenuItem.separatorItem];
    [actions addItemWithTitle:TSLocalized(@"MultipleReplace.ShowInFinder", @"Show in Finder") action:@selector(showInFinder:) keyEquivalent:@""].target = self;
    self.removeSetButton = bar.removeButton;

    // A sidebar flush with the window's edges, as CotEditor's (AppKit's own sidebar floats as glass in macOS 26).
    NSVisualEffectView *view = TSListSidebarView(scroll, bar);
    NSViewController *controller = [NSViewController new];
    controller.view = view;
    return controller;
}

/// The rules in order with ＋|− and the set's options under them; the actions at the bottom right.
- (NSViewController *)makeRuleArea
{
    NSTextField *heading = [NSTextField labelWithString:TSLocalized(@"MultipleReplace.RulesHeading", @"Apply the rules from the top down:")];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    NSScrollView *scroll = [self scroll:self.ruleTable.tableView];

    NSImage *plus = [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:TSLocalized(@"MultipleReplace.AddRule", @"Add a Rule")] ?: [NSImage new];
    NSImage *minus = [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:TSLocalized(@"MultipleReplace.RemoveRule", @"Remove the Selected Rules")] ?: [NSImage new];
    self.ruleButtons = [NSSegmentedControl segmentedControlWithImages:@[plus, minus] trackingMode:NSSegmentSwitchTrackingMomentary
                                                               target:self action:@selector(ruleButtonClicked:)];
    self.ruleButtons.segmentStyle = NSSegmentStyleSeparated;
    [self.ruleButtons setToolTip:TSLocalized(@"MultipleReplace.AddRule", @"Add a Rule") forSegment:0];
    [self.ruleButtons setToolTip:TSLocalized(@"MultipleReplace.RemoveRule", @"Remove the Selected Rules") forSegment:1];
    for (NSInteger segment = 0; segment < 2; segment++)
        [self.ruleButtons setWidth:28 forSegment:segment];

    // The options of the whole set (the popover's title names it).
    NSString *optionsTip = TSLocalized(@"MultipleReplace.SetOptions", @"Options for This Set");
    NSImage *ellipsis = [NSImage imageWithSystemSymbolName:@"ellipsis.circle" accessibilityDescription:optionsTip] ?: [NSImage new];
    self.optionsButton = [NSButton buttonWithImage:ellipsis target:self action:@selector(showOptions:)];
    self.optionsButton.toolTip = optionsTip;
    [self.optionsButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    // A message wraps rather than being cut: in some languages a rule's problem is two or three lines long.
    self.statusField = [NSTextField wrappingLabelWithString:@""];
    self.statusField.selectable = NO;
    self.statusField.textColor = NSColor.secondaryLabelColor;
    self.statusField.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    [self.statusField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.statusField setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.statusField setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    for (NSView *child in @[self.ruleButtons, self.statusField, self.optionsButton])
        child.translatesAutoresizingMaskIntoConstraints = NO;

    self.inSelectionBox = [NSButton checkboxWithTitle:TSLocalized(@"AdvancedFind.InSelection", @"In selection") target:self action:@selector(inSelectionChanged:)];
    NSButton *highlight = [self button:@"AdvancedFind.HighlightAll" english:@"Highlight All" action:@selector(highlight:)];
    // ▾ applies the set to the TeX sources of the main window's root (spec §2.7.1); the item's title is set when it is
    // validated, by the window's opener, which the application sets.
    NSMenu *replaceMenu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *texRoot = [replaceMenu addItemWithTitle:TSLocalized(@"TeXRootSearch.Menu.ApplySameRoot", @"Apply to TeX Sources with the Same TEX root…")
                                                 action:@selector(applySetToTeXRootSources:) keyEquivalent:@""];
    texRoot.identifier = @"TSTeXRootSearch.multipleReplaceItem";
    texRoot.target = TSAdvancedFindController.texRootSearchTarget;
    replaceMenu.delegate = self;
    TSMultipleReplaceComboButton *replace = [TSMultipleReplaceComboButton comboButtonWithTitle:TSLocalized(@"AdvancedFind.ReplaceAll", @"Replace All")
                                                                                          menu:replaceMenu target:self action:@selector(replaceAll:)];
    self.actionButtons = @[highlight, replace];
    NSView *actions = [self stackOf:@[self.inSelectionBox, highlight, replace] spacing:12];

    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 400)];
    for (NSView *child in @[heading, scroll, self.ruleButtons, self.statusField, self.optionsButton, actions])
        [view addSubview:child];
    NSLayoutGuide *safe = view.safeAreaLayoutGuide;
    // A message of one line is on the line of the buttons; a longer one starts there and goes down.
    NSLayoutConstraint *centered = [self.statusField.centerYAnchor constraintEqualToAnchor:self.ruleButtons.centerYAnchor];
    centered.priority = NSLayoutPriorityDefaultHigh;
    NSLayoutConstraint *close = [actions.topAnchor constraintEqualToAnchor:self.ruleButtons.bottomAnchor constant:16];
    close.priority = NSLayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[centered, close]];
    [NSLayoutConstraint activateConstraints:@[
        [heading.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],
        [heading.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
        [heading.trailingAnchor constraintLessThanOrEqualToAnchor:view.trailingAnchor constant:-20],
        [scroll.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:8],
        [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
        [scroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-20],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:100],
        // ＋|− on the left, ⋯ on the right, the message between them (wrapped, it may take more lines)
        [self.ruleButtons.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:8],
        [self.ruleButtons.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [self.optionsButton.centerYAnchor constraintEqualToAnchor:self.ruleButtons.centerYAnchor],
        [self.optionsButton.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [self.statusField.leadingAnchor constraintEqualToAnchor:self.ruleButtons.trailingAnchor constant:12],
        [self.statusField.trailingAnchor constraintEqualToAnchor:self.optionsButton.leadingAnchor constant:-12],
        [self.statusField.topAnchor constraintGreaterThanOrEqualToAnchor:scroll.bottomAnchor constant:8],
        // The actions at the right of the bottom row
        [actions.topAnchor constraintGreaterThanOrEqualToAnchor:self.ruleButtons.bottomAnchor constant:16],
        [actions.topAnchor constraintGreaterThanOrEqualToAnchor:self.statusField.bottomAnchor constant:12],
        [actions.leadingAnchor constraintGreaterThanOrEqualToAnchor:scroll.leadingAnchor],
        [actions.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [actions.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-20],
    ]];
    NSViewController *controller = [NSViewController new];
    controller.view = view;
    return controller;
}

- (void)buildContent
{
    NSViewController *sidebar = [self makeSidebar];
    NSWindow *window = self.window;
    if (window)
        TSInstallListSidebar(window, sidebar, [self makeRuleArea], TSSidebarWidth, 480, @"TSMultipleReplaceSplit");
    [self fitSetColumn];
}

#pragma mark Sets

- (void)reloadSets
{
    NSString *selected = self.selectedSetName;
    self.setNames = self.library.setNames;
    [self.setTable reloadData];
    NSUInteger index = selected ? [self.setNames indexOfObject:selected] : NSNotFound;
    if (index == NSNotFound && self.setNames.count > 0)
        index = 0;
    if (index != NSNotFound)
        [self selectSetNamed:self.setNames[index]];
    else
        [self showSetNamed:nil];
}

- (void)selectSetNamed:(NSString *)name
{
    NSUInteger index = [self.setNames indexOfObject:name];
    if (index == NSNotFound)
        return;
    [self.setTable selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    [self showSetNamed:name];
}

- (void)showSetNamed:(nullable NSString *)name
{
    NSString *_Nullable shown = self.selectedSetName;
    NSError *error = nil;
    TSRegexMultipleReplace *_Nullable set = nil;
    if (name != nil) {
        NSString *wanted = name;
        if (shown && [shown isEqualToString:wanted] && self.ruleTable.set)
            return;
    }
    // What is being typed in a rule goes in the set shown until now; if it cannot, that set stays chosen.
    if (![self.ruleTable commitEditing]) {
        if (shown != nil) {
            NSString *previous = shown;
            NSUInteger index = [self.setNames indexOfObject:previous];
            if (index != NSNotFound)
                [self.setTable selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
        }
        return;
    }
    NSData *_Nullable file = nil;
    if (name != nil) {
        NSString *wanted = name;
        set = [self.library setNamed:wanted error:&error];
        file = set ? TSFileIdentity([self.library URLForName:wanted]) : nil;
    }
    self.selectedSetName = set ? name : nil;
    self.shownFile = file;
    self.ruleTable.set = set;
    [self showStatus:error ? error.localizedDescription : @"" error:error != nil];
    [self updateSetButtons];
}

- (BOOL)saveSet:(TSRegexMultipleReplace *)set
{
    NSString *_Nullable shown = self.selectedSetName;
    if (shown != nil) {
        NSString *name = shown;
        NSError *error = nil;
        if (![self.library saveSet:set named:name error:&error]) {
            [self showStatus:error.localizedDescription error:YES];
            return NO;
        }
        // A file saved atomically is a new file.
        self.shownFile = TSFileIdentity([self.library URLForName:name]);
    }
    [self showProblems];
    return YES;
}

/// A change that could not be saved is saved again only into the file the set was read from or last saved in. When
/// that file was renamed, replaced or removed outside TeXShop, the change is given up with its error, so that no other
/// set's file is written.
- (BOOL)canSaveAgain
{
    NSString *_Nullable shown = self.selectedSetName;
    NSData *_Nullable recorded = self.shownFile;
    if (shown != nil && recorded != nil) {
        NSString *name = shown;
        NSData *file = recorded;
        NSData *_Nullable current = TSFileIdentity([self.library URLForName:name]);
        if (current != nil && [current isEqualToData:file])
            return YES;
    }
    [self showProblems];
    return NO;
}

- (BOOL)commitEditingOfSetNamed:(NSString *)name
{
    NSString *_Nullable shown = self.selectedSetName;
    if (shown == nil || ![shown isEqualToString:name])
        return YES;
    return [self.ruleTable commitEditing];
}

- (void)showStatus:(NSString *)message error:(BOOL)error
{
    self.statusField.stringValue = message;
    self.statusField.textColor = error ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
}

- (void)showProblems
{
    TSRegexMultipleReplace *_Nullable shown = self.ruleTable.set;
    NSDictionary<NSNumber *, NSError *> *problems = @{};
    if (shown != nil) {
        TSRegexMultipleReplace *set = shown;
        problems = TSMultipleReplaceProblems(set);
    }
    if (problems.count == 0) {
        [self showStatus:@"" error:NO];
        return;
    }
    NSNumber *first = [problems.allKeys sortedArrayUsingSelector:@selector(compare:)].firstObject;
    NSString *format = TSLocalized(@"MultipleReplace.Problem", @"Rule %lu is skipped: %@");
    [self showStatus:[NSString stringWithFormat:format, first.unsignedLongValue + 1, problems[first].localizedDescription] error:YES];
}

- (IBAction)addSet:(nullable id)sender
{
    if (![self.ruleTable commitEditing])
        return;
    NSString *name = [self.library availableNameForName:TSLocalized(@"MultipleReplace.Untitled", @"Untitled")];
    TSRegexReplacementRule *rule = [[TSRegexReplacementRule alloc] initWithFindString:@"" replaceString:@"" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
    TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:@[rule] textualOptions:TSRegexMultipleReplace.defaultTextualOptions
                                                       regularExpressionOptions:TSRegexMultipleReplace.defaultRegularExpressionOptions
                                                              replacementSyntax:TSRegexReplacementSyntaxICU];
    NSError *error = nil;
    if (![self.library saveSet:set named:name error:&error]) {
        [self showStatus:error.localizedDescription error:YES];
        return;
    }
    self.selectedSetName = nil;
    self.setNames = self.library.setNames;
    [self.setTable reloadData];
    [self selectSetNamed:name];
    NSInteger row = (NSInteger)[self.setNames indexOfObject:name];
    if (self.window.isVisible && row >= 0) { // the name is edited at once
        NSView *field = [self.setTable viewAtColumn:0 row:row makeIfNecessary:YES].subviews.firstObject;
        if ([field isKindOfClass:[NSTextField class]])
            [(NSTextField *)field selectText:nil];
    }
}

- (IBAction)duplicateSet:(nullable id)sender
{
    if (![self.ruleTable commitEditing])
        return;
    NSString *name = self.selectedSetName;
    TSRegexMultipleReplace *set = self.ruleTable.set;
    if (!name || !set)
        return;
    NSString *copyName = [self.library availableNameForName:[NSString stringWithFormat:TSLocalized(@"MultipleReplace.CopyName", @"%@ copy"), name]];
    NSError *error = nil;
    if (![self.library saveSet:set named:copyName error:&error])
        [self showStatus:error.localizedDescription error:YES];
    self.setNames = self.library.setNames;
    [self.setTable reloadData];
    [self selectSetNamed:copyName];
}

/// The set chosen in the list, even one that cannot be read.
- (nullable NSString *)listedSetName
{
    NSInteger row = self.setTable.selectedRow;
    return row >= 0 && (NSUInteger)row < self.setNames.count ? self.setNames[(NSUInteger)row] : nil;
}

- (IBAction)removeSet:(nullable id)sender
{
    if (![self.ruleTable commitEditing])
        return;
    NSString *name = self.listedSetName;
    if (!name)
        return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:TSLocalized(@"MultipleReplace.RemoveQuestion", @"Move “%@” to the Trash?"), name];
    [alert addButtonWithTitle:TSLocalized(@"MultipleReplace.MoveToTrash", @"Move to Trash")];
    [alert addButtonWithTitle:TSLocalized(@"AdvancedFind.Cancel", @"Cancel")];
    NSWindow *window = self.window;
    if (!window)
        return;
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn)
            return;
        NSError *error = nil;
        if (![self.library removeSetNamed:name error:&error])
            [self showStatus:error.localizedDescription error:YES];
        self.selectedSetName = nil;
        [self reloadSets];
    }];
}

- (void)importSet:(id)sender
{
    if (![self.ruleTable commitEditing])
        return;
    NSOpenPanel *open = [NSOpenPanel openPanel];
    open.allowsMultipleSelection = YES;
    NSWindow *window = self.window;
    if (!window)
        return;
    [open beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK)
            return;
        NSString *last = nil;
        for (NSURL *url in open.URLs) {
            NSError *error = nil;
            NSString *name = [self.library importFileAtURL:url error:&error];
            if (name)
                last = name;
            else
                [self showStatus:error.localizedDescription error:YES];
        }
        self.setNames = self.library.setNames;
        [self.setTable reloadData];
        if (last)
            [self selectSetNamed:last];
    }];
}

- (void)exportSet:(id)sender
{
    if (![self.ruleTable commitEditing])
        return;
    NSString *name = self.selectedSetName;
    NSWindow *window = self.window;
    if (!name || !window)
        return;
    NSSavePanel *save = [NSSavePanel savePanel];
    save.nameFieldStringValue = [name stringByAppendingPathExtension:TSMultipleReplaceLibrary.fileExtension] ?: name;
    [save beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        NSError *error = nil;
        NSURL *_Nullable chosen = save.URL;
        if (response != NSModalResponseOK || chosen == nil)
            return;
        NSURL *url = chosen;
        if (![self.library exportSetNamed:name toURL:url error:&error])
            [self showStatus:error.localizedDescription error:YES];
    }];
}

- (void)showInFinder:(id)sender
{
    [NSFileManager.defaultManager createDirectoryAtURL:self.library.directory withIntermediateDirectories:YES attributes:nil error:NULL];
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[self.library.directory]];
}

#pragma mark Set list

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)self.setNames.count;
}

/// The column of names as wide as the visible list, whatever the width of the sidebar, and the table no wider. Again
/// whenever the visible list or the table changes its size: as the window opens and its sets are loaded (loading
/// tiles the table again, wider than the list), and as the sidebar is resized.
- (void)fitSetColumn
{
    NSTableColumn *column = self.setTable.tableColumns.firstObject;
    NSClipView *clip = self.setTable.enclosingScrollView.contentView;
    if (!column || !clip || self.fittingSetColumn)
        return;
    self.fittingSetColumn = YES;
    CGFloat visible = NSWidth(clip.bounds);
    CGFloat width = MAX(column.minWidth, visible - self.setTable.intercellSpacing.width);
    if (fabs(column.width - width) > 0.5)
        column.width = width;
    if (fabs(NSWidth(self.setTable.frame) - visible) > 0.5)
        [self.setTable setFrameSize:NSMakeSize(visible, NSHeight(self.setTable.frame))];
    self.fittingSetColumn = NO;
}

- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)column row:(NSInteger)row
{
    NSTextField *field = [NSTextField textFieldWithString:self.setNames[(NSUInteger)row]];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    field.delegate = self;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.allowsExpansionToolTips = YES;
    NSTableCellView *cell = [TSMultipleReplaceRuleTable cellWithControl:field];
    cell.textField = nil; // plain text, as the list's rows: the source list would restyle its own text field
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    NSInteger row = self.setTable.selectedRow;
    [self showSetNamed:row >= 0 ? self.setNames[(NSUInteger)row] : nil];
}

/// Renaming in the list renames the file.
- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    NSTextField *field = notification.object;
    NSInteger row = [self.setTable rowForView:field];
    if (row < 0)
        return;
    NSString *old = self.setNames[(NSUInteger)row], *new = field.stringValue;
    // The rules shown are saved first: while they cannot be, no set is renamed (the error stays).
    if (![self.ruleTable commitEditing]) {
        field.stringValue = old;
        return;
    }
    NSError *error = nil;
    if (![self.library renameSetNamed:old to:new error:&error]) {
        field.stringValue = old;
        [self showStatus:error.localizedDescription error:YES];
        return;
    }
    // The set shown keeps its rules under the new name; another set renamed is shown as any set chosen.
    NSString *_Nullable shown = self.selectedSetName;
    if (shown != nil && [shown isEqualToString:old])
        self.selectedSetName = new;
    self.setNames = self.library.setNames;
    [self.setTable reloadData];
    [self selectSetNamed:new];
}

#pragma mark Rules and running

- (void)addRule:(id)sender { [self.ruleTable addRule]; }
- (void)removeRules:(id)sender { [self.ruleTable removeSelectedRules]; }
- (void)ruleButtonClicked:(NSSegmentedControl *)sender
{
    if (sender.selectedSegment == 0)
        [self addRule:sender];
    else if (sender.selectedSegment == 1)
        [self removeRules:sender];
}
- (void)ruleSelectionChanged:(NSNotification *)notification { [self updateSetButtons]; }

/// The buttons that need a set (the options, ＋ of the rules), a selected rule (− of the rules) or a set chosen in
/// the list (− of the sets): gray otherwise, never a button that does nothing.
- (void)updateSetButtons
{
    BOOL set = self.ruleTable.set != nil;
    self.optionsButton.enabled = set;
    [self.ruleButtons setEnabled:set forSegment:0];
    [self.ruleButtons setEnabled:set && self.ruleTable.tableView.selectedRowIndexes.count > 0 forSegment:1];
    self.removeSetButton.enabled = self.listedSetName != nil;
}

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    if (item.action == @selector(duplicateSet:) || item.action == @selector(exportSet:))
        return self.ruleTable.set != nil;
    if (item.action == @selector(removeSet:))
        return self.listedSetName != nil;
    return YES;
}

- (void)inSelectionChanged:(NSButton *)sender { self.inSelection = sender.state == NSControlStateValueOn; }

- (void)setInSelection:(BOOL)inSelection
{
    _inSelection = inSelection;
    self.inSelectionBox.state = inSelection ? NSControlStateValueOn : NSControlStateValueOff;
}

- (NSView *)makeOptionsView
{
    TSRegexMultipleReplace *set = self.ruleTable.set;
    TSAdvancedFindOptionsForm *form = [[TSAdvancedFindOptionsForm alloc] initWithStyle:TSAdvancedFindOptionsFormStyleSet
        textualOptions:set ? set.textualOptions : TSRegexMultipleReplace.defaultTextualOptions
        regularExpressionOptions:set ? set.regularExpressionOptions : TSRegexMultipleReplace.defaultRegularExpressionOptions
        replacementSyntax:set ? set.replacementSyntax : TSRegexReplacementSyntaxICU];
    // Titled with the set's name: the options belong to the whole set, not to a rule.
    NSString *name = self.selectedSetName ?: @"";
    [form insertTitle:[NSString stringWithFormat:TSLocalized(@"MultipleReplace.SetOptionsTitle", @"Options for “%@”"), name] rows:@[]];
    NSTextField *title = (NSTextField *)form.view.arrangedSubviews.firstObject;
    title.lineBreakMode = NSLineBreakByTruncatingMiddle; // a long name does not widen the popover
    [title setContentCompressionResistancePriority:NSLayoutPriorityFittingSizeCompression - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    title.toolTip = name;
    __weak typeof(self) weakSelf = self;
    form.changeHandler = ^(TSAdvancedFindOptionsForm *changed) {
        if (![weakSelf.ruleTable commitEditing]) {
            // Nothing is changed: the form shows the options of the set again.
            TSRegexMultipleReplace *_Nullable shown = weakSelf.ruleTable.set;
            if (shown != nil) {
                TSRegexMultipleReplace *kept = shown;
                [changed reloadTextualOptions:kept.textualOptions regularExpressionOptions:kept.regularExpressionOptions replacementSyntax:kept.replacementSyntax];
            }
            return;
        }
        TSRegexMultipleReplace *current = weakSelf.ruleTable.set;
        if (!current)
            return;
        TSRegexMultipleReplace *updated = [[TSRegexMultipleReplace alloc] initWithRules:current.rules textualOptions:changed.textualOptions
                                                               regularExpressionOptions:changed.regularExpressionOptions replacementSyntax:changed.replacementSyntax];
        [weakSelf.ruleTable changeSet:updated];
    };
    self.optionsForm = form;
    return form.view;
}

- (void)showOptions:(NSButton *)sender
{
    if (!self.ruleTable.set)
        return;
    NSViewController *controller = [NSViewController new];
    NSView *view = [self makeOptionsView];
    [view layoutSubtreeIfNeeded];
    controller.preferredContentSize = view.fittingSize; // otherwise the popover squeezes the rows
    [view setFrameSize:view.fittingSize];
    controller.view = view;
    self.optionsPopover = [NSPopover new];
    self.optionsPopover.behavior = NSPopoverBehaviorTransient;
    self.optionsPopover.contentViewController = controller;
    self.optionsPopover.contentSize = controller.preferredContentSize;
    [self.optionsPopover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMaxY];
}

- (nullable NSTextView *)target:(nullable NSTextView *)textView
{
    return textView ?: TSAdvancedFindController.targetTextView;
}

- (BOOL)replaceAllInTextView:(nullable NSTextView *)textView
{
    NSTextView *target = [self target:textView];
    TSRegexMultipleReplace *set = [self.ruleTable commitEditing] ? self.ruleTable.set : nil; // the rules as they are typed
    if (!target || !set) {
        self.findController.beepHandler();
        return NO;
    }
    __weak typeof(self) weakSelf = self;
    return [self.findController applyMultipleReplace:set inTextView:target inSelection:self.inSelection completion:^(TSRegexMultipleReplaceResult *_Nullable result) {
        [weakSelf showResult:result];
    }];
}

/// The status line after a multiple replacement; nothing when it was cancelled (the find panel's status says so) or
/// the text changed meanwhile.
- (void)showResult:(nullable TSRegexMultipleReplaceResult *)result
{
    if (!result)
        return;
    {
        NSString *message = [NSString stringWithFormat:TSLocalized(@"AdvancedFind.Replaced", @"%lu replaced"), (unsigned long)result.totalCount];
        if (result.errors.count > 0) {
            NSMutableArray<NSString *> *numbers = [NSMutableArray array];
            for (NSNumber *index in [result.errors.allKeys sortedArrayUsingSelector:@selector(compare:)])
                [numbers addObject:@(index.unsignedIntegerValue + 1).stringValue];
            NSString *format = TSLocalized(@"MultipleReplace.SkippedRules", @"(rule %@ skipped; see ⚠︎)");
            message = [message stringByAppendingFormat:@" %@", [NSString stringWithFormat:format, [numbers componentsJoinedByString:@", "]]];
        }
        [self showStatus:message error:NO];
    }
}

- (BOOL)highlightInTextView:(nullable NSTextView *)textView
{
    NSTextView *target = [self target:textView];
    TSRegexMultipleReplace *set = [self.ruleTable commitEditing] ? self.ruleTable.set : nil; // the rules as they are typed
    if (!target || !set) {
        self.findController.beepHandler();
        return NO;
    }
    NSUInteger count = [self.findController highlightMultipleReplace:set inTextView:target inSelection:self.inSelection];
    [self showStatus:[NSString stringWithFormat:TSLocalized(@"AdvancedFind.Found", @"%lu found"), (unsigned long)count] error:NO];
    return count > 0;
}

- (void)replaceAll:(id)sender { [self replaceAllInTextView:nil]; }

- (void)applicationDidUpdate:(NSNotification *)notification
{
    if (self.window.isVisible || TSAdvancedFindController.testTargetTextView)
        [self updateButtons];
}

/// Highlight and Replace All, as the panel's buttons: Replace All is gray in a read-only text view. With no target
/// they stay as they are and beep.
- (void)updateButtons
{
    [self updateSetButtons];
    NSTextView *target = [self target:nil];
    TSAdvancedFindController *controller = self.findController;
    static const TSAdvancedFindAction actions[] = {TSAdvancedFindActionHighlight, TSAdvancedFindActionReplaceAll};
    NSArray<NSControl *> *buttons = self.actionButtons;
    for (NSUInteger index = 0; index < buttons.count && index < sizeof(actions) / sizeof(actions[0]); index++) {
        BOOL enabled = target ? [controller validateAction:actions[index] forTextView:target] : controller.runningTask == nil;
        if (buttons[index].enabled != enabled)
            buttons[index].enabled = enabled;
    }
}

#pragma mark Theme

- (void)observeValueForKeyPath:(nullable NSString *)keyPath ofObject:(nullable id)object change:(nullable NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(nullable void *)context
{
    if (context == TSRuleAppearanceContext)
        [self fieldStyleDidChange:nil];
    else
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)fieldStyleDidChange:(nullable NSNotification *)notification
{
    self.fieldStyle = [TSAdvancedFindFieldStyle styleForWindow:self.window];
    [self updateCellLook];
    [self.ruleTable reloadFieldCells];
}

/// The theme's colors on the rows only when its background is as light or as dark as the table.
- (void)updateCellLook
{
    self.cellsTakeThemeColors = [self.fieldStyle matchesAppearance:[TSAdvancedFindFieldStyle appearanceForWindow:self.window]];
}

- (void)dealloc
{
    [NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:TSRuleAppearanceContext];
    [self.window removeObserver:self forKeyPath:@"effectiveAppearance" context:TSRuleAppearanceContext];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (void)highlight:(id)sender { [self highlightInTextView:nil]; }

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    for (NSMenuItem *item in menu.itemArray)
        if (item.action == @selector(applySetToTeXRootSources:))
            item.target = TSAdvancedFindController.texRootSearchTarget;
}

@end
