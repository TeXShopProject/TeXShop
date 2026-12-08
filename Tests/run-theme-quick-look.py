#!/usr/bin/env python3
"""Settings › Themes: the Quick Look of a theme (see ThemeQuickLook.m).

Compiled unchanged: the theme list (TSSettingsThemeList.m) and the preview (TSSettingsThemePreview.m), what Settings
gives them (-themeListStyleForColors: of TSPreferences-Color.m) and what it does
with the list's choices and renames and on coming back to TeXShop (SETTINGS_METHODS below), the style of a
theme (TSAppDelegate.m, "Advanced Find field style") with the scanner options of a source
(TSSourceScannerOptions.h), TSAdvancedFindFieldStyle, TSColorSupport, TSReverseSyncMark.h, TSLayoutManager, the theme
files' store and Sources/Syntax.
Checked:
- the sample view, which shows all the theme's colors whatever the settings: the text and background of the theme,
  opaque; the colors of commands, comments, $, parentheses, braces, square brackets and the arguments of \\index and
  \\footnote as temporary attributes, also with syntax coloring and those settings off; an expl3 function and variable
  in their colors and the fullwidth letters in the foreground and background the theme gives such characters (each,
  both or neither), with the settings for them off; all of it the same as a scanner with the options of a
  source with every coloring on gives, also with the older spelling settings that color some square brackets as
  braces; with the yen sign for the character that begins commands, the sample written and colored so, the
  arguments of \\index and \\footnote in their colors too; the word "selection"
  shown as selected on the selection color (the theme's, or the system's with the system's text color); the words
  "SyncTeX target" marked as the source marks where a reverse sync went: on the theme's color for it (the built-in one
  without it), in black or white as reads there, underlined where the mark hardly differs from the background or the
  highlight of the active line; the tab with the marker of the kind the settings choose, in the theme's color for
  invisible characters, also with those characters hidden, and no other marker; the line with the
  insertion point (the one of \\emph) in the theme's color, also with that setting off or the block cursor on; the
  braces of the argument of \\emph in the theme's color for matched braces, and what they enclose, braces included, on
  its color for that over the line, also with those settings off; the source font at its own size up to 24 points, a
  larger one at 24; the view as large as its ten lines and margins, none of them long; the light or dark appearance of
  the theme's background; the opacity the theme gives source windows, drawn over a color: of two themes that differ
  in nothing else, the one of half opacity lets half of that color through;
- the list: each row has the eye, named Quick Look, after its marks, and it never takes the keyboard; it is drawn on
  selected and other rows in a light and a dark window; a click selects the row and shows the sample beside it, a
  second click closes it, and the click whose press closed the popover leaves it closed; a click on the eye of the
  row whose name is being edited takes the name and shows the sample under it, where the new name moves the row too;
  the Space bar shows and closes the sample of the selected row, and is part of a name typed to select its row while
  one is being typed (AppKit's own pause ends the name, and a shorter one does not); Escape closes the sample; with the
  arrow keys the sample follows the selection, also while the list scrolls for them, and a row the key selected that
  the list or the pane around it hides is brought into view as far as needed, in the list and in the pane, for the
  sample in the same popover; when the list scrolls on after a key (as its animation does), when a key only scrolls
  the list (End), and when the list or the pane around it is scrolled by hand, the sample moves with its row as it is
  (the same view, not read again; not for news of bounds that did not scroll), and closes when the row has left the
  view (Home, scrolling it away); Return and Rename, which begin the editing of a name, close it; reading the list
  again, saving, renaming or losing the theme shown, hiding the list and taking it out of its window close it;
- themes changed elsewhere: the sample shows what the theme's file held when it was opened (a file written while it is
  shown leaves it, also at a key that leaves the selection on its row, as the down arrow on the last row; the sample
  that follows the selection back reads the file again); it closes when TeXShop is left and when its window is
  minimized or closed (not another window), and opened again it has the colors the file has then; a click on the eye of a theme whose file was renamed elsewhere (in case only or to another name) or cannot be
  read, on a row not selected, opens nothing and changes nothing: the selection, what Settings was told (choice,
  renames, errors, the theme of Light Mode) and the marks stay; the Space bar on such a selected row neither; the eye
  of another theme selects its row and opens it, once, also in place of another sample; the list read again has the
  new names; while another name is edited, a click on the eye of a name gone takes the name typed and does no more;
- with Settings (its methods for the list's choices and renames and for coming back to TeXShop, from
  TSPreferences-Color.m): the down arrow onto a theme renamed elsewhere (in case only or to another name) or that
  cannot be read tells Settings the same, and leaves the same row, theme edited, themes of Light and Dark Mode and
  errors, with the sample shown as without it (on any volume: a theme renamed in case only may still be read under
  its old name, or be gone), and the sample closes with no new one asked for; back in TeXShop after the theme edited
  was renamed elsewhere in case only, what Settings makes of it is as before, and the Space bar opens the sample of
  the row selected then, whichever it is.

The list stands in a window that is never put on screen, the popover is never shown (the preview asks NSPopover, whose
method that shows it is replaced in the test by one that notes what was asked), and the settings stay in memory.

  --mutations          break one rule at a time and check that the test notices
  --pictures FOLDER    draw the list (light and dark) and the samples of the themes given into PNG files, and stop
  THEME.plist ...      with --pictures: the theme files to draw (default: four of TeXShop's)
"""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import argparse, os, plistlib, shutil, subprocess, sys, tempfile
sys.path.insert(0, str(Path(__file__).resolve().parent))
from production_fragments import method, verify_embedded
from source_tree import include_args

ROOT = Path(__file__).resolve().parents[1]
THEMES = ROOT / 'Resources/TeXShop/Themes'
STRINGS = ROOT / 'Resources/Interfaces/Base.lproj/SettingsCategories.strings'
LIST = 'Sources/Settings/TSSettingsThemeList.m'
PREVIEW = 'Sources/Settings/TSSettingsThemePreview.m'
SETTINGS = 'Sources/Settings/TSPreferences-Color.m'
DELEGATE = 'Sources/App/TSAppDelegate.m'
SCANNER = 'Sources/Syntax/TSSyntaxTeXScanner.m'
STYLE_METHOD = '- (TSAdvancedFindFieldStyle * _Nonnull)themeListStyleForColors:(NSDictionary<NSString *, id> * _Nonnull)colors\n{'
# What Settings does with the list's choices and renames, and coming back to TeXShop (the Settings class of the test).
SETTINGS_METHODS = ['static NSString *TSThemeTitle(NSString *title) {', '- (void)themesMayHaveChangedOutside:(NSNotification *)notification\n{',
                    '- (void)fillThemeMenus\n{', '- (void)loadEditingTheme\n{',
                    '- (void)themeListDidChooseTitle:(nullable NSString *)title\n{',
                    '- (void)themeListDidChangeTitle:(nullable NSString *)changedTitle to:(nullable NSString *)newTitle\n{',
                    '- (nullable NSString *)lightThemeTitle {', '- (nullable NSString *)darkThemeTitle {']
UNCHANGED = ['Sources/Editor/TSLayoutManager.m', 'Sources/Find/TSAdvancedFindHighlights.m', 'Sources/Settings/TSThemeFileStore.m', 'Sources/Windows/TSListBottomBar.m', 'Sources/App/globals.m', 'Sources/Editor/TSColorSupport.m',
             'Sources/App/TSLibraryRepair.m', 'Sources/Find/TSAdvancedFindFieldStyle.m', 'Sources/Syntax/TSSyntaxScanner.m',
             'Sources/Syntax/TSSyntaxHighlighter.m', 'Sources/Syntax/TSSyntaxColorScheme.m', 'Sources/Syntax/TSSyntaxTeXOptions.m',
             'Sources/Syntax/TSSyntaxXMLScanning.m']

MUTATIONS = {
    'the click does not select the row': (LIST, '    if (table.selectedRow != row) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];\n', ''),
    'a second click shows again': (LIST, '    if (shown) {\n        [self.preview close];\n        return;\n    }\n', ''),
    'the click after a press that closed the popover shows again': (LIST, ' || [self.preview closedTitle:title atPressOfEvent:NSApp.currentEvent];', ';'),
    'the click on the row whose name was edited looks for the old name': (LIST, '        if (newName != nil && TSThemeListSameTitle(self.renamedFrom, title)) title = newName;\n', ''),
    'the eye takes the keyboard': (LIST, '    button.refusesFirstResponder = YES;\n', ''),
    'the Space bar shows nothing': (LIST, '        if (!event.isARepeat) [self toggleQuickLook:self.tableView];\n', ''),
    'the Space bar toggles while held': (LIST, '        if (!event.isARepeat) [self toggleQuickLook:self.tableView];', '        [self toggleQuickLook:self.tableView];'),
    'the Space bar in a typed name shows the sample': (LIST, '    self.typedNameTookSpace = YES;\n', ''),
    'the Space bar is kept from a typed name': (LIST, '    if (typed.length == 0) return NO;\n    self.typedNameTookSpace = YES;\n    return YES;', '    return NO;'),
    'the Space bar pressed alone goes on to the views around the list': (LIST, '    if (list != nil && list.spaceBeingHandled == event) return;\n', ''),
    'Escape leaves the sample': (LIST, '        [list.preview close];\n        return;\n    }\n    // The Space bar goes', '        return;\n    }\n    // The Space bar goes'),
    'the sample stays with the row left': (LIST, '    [self previewFollowsSelectionBringingRowIntoView:moved];\n', ''),
    'the sample is read again on a key that leaves its row where it was': (LIST, '    if (!moved && ![self isEditingName] && TSThemeListSameTitle(self.preview.shownTitle, [self selectedTitle])) return;\n', ''),
    'the sample stays on its row when Return begins the editing of its name': (LIST, 'if (!moved && ![self isEditingName] && TSThemeListSameTitle(', 'if (!moved && TSThemeListSameTitle('),
    'the sample stays when the selection moves to a theme it cannot show': (LIST, '    if (read == nil) {\n        [self.preview close];\n        return;\n    }\n    NSDictionary<NSString *, id> *colors = read;\n    [self placePreviewOfTitle',
                                                                            '    if (read == nil) return;\n    NSDictionary<NSString *, id> *colors = read;\n    [self placePreviewOfTitle'),
    'the sample follows a key without bringing its row into view': (LIST, '    [self previewFollowsSelectionBringingRowIntoView:moved];', '    [self previewFollowsSelectionBringingRowIntoView:NO];'),
    'the pane is not scrolled for a row a key selected': (LIST, '        [document scrollRectToVisible:[document convertRect:rect fromView:table]];\n', ''),
    'the list is not scrolled for a row a key selected': (LIST, '    [table scrollRowToVisible:row];\n    NSRect rect = [table rectOfRow:row];', '    NSRect rect = [table rectOfRow:row];'),
    'scrolling the list leaves the sample where it was': (LIST, '    if (!NSEqualPoints(origin, self.previewScrollOrigin)) [self previewMovesWithRow];', '    (void)origin;'),
    'scrolling the list closes the sample': (LIST, '    if (!NSEqualPoints(origin, self.previewScrollOrigin)) [self previewMovesWithRow];', '    if (!NSEqualPoints(origin, self.previewScrollOrigin)) [self.preview close];'),
    'a sample whose row left the view stays': (LIST, '    if (NSIsEmptyRect(rect) || table.window == nil) {', '    if (table.window == nil) {'),
    'the sample is not moved with its row': (LIST, '    [self.preview moveRelativeToRect:rect ofView:table];\n', ''),
    'the place of a moved sample is not kept': (LIST, '    self.previewScrollOrigin = table.enclosingScrollView.contentView.bounds.origin;\n    self.outerOriginsAtPreview = [self outerScrollOrigins];\n    [self.preview moveRelativeToRect', '    [self.preview moveRelativeToRect'),
    'the popover is not moved': (PREVIEW, '    // Shown again, a popover that is shown moves to the rect given and keeps its content.\n    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxX];\n', ''),
    'a key that only scrolls the list closes the sample': (LIST, '        [self previewMovesWithRow];\n        return;\n    }\n    // The key left the same row', '        [self.preview close];\n        return;\n    }\n    // The key left the same row'),
    'the arrow keys\' scrolling closes the sample': (LIST, '    if (self.handlingKey || self.placingSample || self.preview.shownTitle == nil) return;', '    if (self.placingSample || self.preview.shownTitle == nil) return;'),
    'a key that only scrolls the list leaves the sample': (LIST, '    if (self.tableView.selectedRow == self.rowBeforeKey && !NSEqualPoints(origin, self.scrollOriginBeforeKey)) {', '    if (NO) {'),
    'the sample stays when Return begins the editing of a name': (LIST, '    if (title == nil || [self isEditingName]) {', '    if (title == nil) {'),
    'the sample stays when Rename begins the editing of a name': (LIST, '    // The sample is of a theme under its name: it does not stay while the name is typed.\n    [self.preview close];\n', ''),
    'reading the list again leaves the sample': (LIST, '- (void)reload\n{\n    [self.preview close];\n', '- (void)reload\n{\n'),
    'a rename leaves the sample': (LIST, '    [self.owner themeListDidChangeTitle:oldTitle to:newTitle];\n    [self.preview close];\n', '    [self.owner themeListDidChangeTitle:oldTitle to:newTitle];\n'),
    'saved colors leave the sample': (LIST, '    if (TSThemeListSameTitle(self.preview.shownTitle, title)) [self.preview close];\n    [self.tableView reloadDataForRowIndexes:', '    [self.tableView reloadDataForRowIndexes:'),
    'the sample stays when the list leaves its window': (LIST, '    if (newWindow == nil) [self.list.preview close];', '    (void)newWindow;'),
    'the sample opens under the old name of a theme renamed elsewhere': (LIST, '    if (!TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) return nil;\n', ''),
    'the eye selects the row before the sample is known to open': (LIST, '    NSDictionary<NSString *, id> *_Nullable read = [self offersQuickLook] ? [self sampleColorsOfTitle:title] : nil;\n    if (read == nil) return;',
                                                                    '    if (table.selectedRow != row) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];\n    NSDictionary<NSString *, id> *_Nullable read = [self offersQuickLook] ? [self sampleColorsOfTitle:title] : nil;\n    if (read == nil) return;'),
    'the sample of another theme stays while the eye selects a row': (LIST, '    NSDictionary<NSString *, id> *colors = read;\n    [self.preview close];\n    if (table.selectedRow != row)', '    NSDictionary<NSString *, id> *colors = read;\n    if (table.selectedRow != row)'),
    'TeXShop left keeps the sample': (LIST, '    [center addObserver:self selector:@selector(applicationDidResignActive:) name:NSApplicationDidResignActiveNotification object:nil];\n', ''),
    'the window minimized or closed keeps the sample': (LIST, '    if (window != nil && notification.object == window) [self.preview close];', '    (void)window;'),
    'the window minimized keeps the sample': (LIST, '    [center addObserver:self selector:@selector(windowWillGoAway:) name:NSWindowWillMiniaturizeNotification object:nil];\n', ''),
    'a name that cannot be taken shows the sample': (LIST, '        self.renameFailed = YES;\n', ''),
    'the eye goes on after a name that cannot be taken': (LIST, '        if (self.renameFailed) {\n            [self.preview close];\n            return;\n        }\n', ''),
    'other scrollers keep the sample': (LIST, '    [center addObserver:self selector:@selector(preferredScrollerStyleDidChange:) name:NSPreferredScrollerStyleDidChangeNotification object:nil];\n', ''),
    'any window minimized or closed closes the sample': (LIST, '    if (window != nil && notification.object == window) [self.preview close];', '    [self.preview close];'),
    'the eye of a name gone looks the theme up on disk': (LIST, '        if (found == NSNotFound) return;\n        row = (NSInteger)found;',
                                                          '        if (found == NSNotFound) {\n            NSString *_Nullable onDisk = [self.store existingTitleForTitle:title];\n            if (onDisk == nil) return;\n            title = onDisk;\n            found = [self.titles indexOfObject:title];\n            if (found == NSNotFound) return;\n        }\n        row = (NSInteger)found;'),
    'the views around the list are not heard': (LIST, '    [self observeOuterScrolling];\n', ''),
    'any news from the pane moves the sample': (LIST, '    if (![[self outerScrollOrigins] isEqualToArray:self.outerOriginsAtPreview]) [self previewMovesWithRow];', '    [self previewMovesWithRow];'),
    'scrolling the pane closes the sample': (LIST, '    if (![[self outerScrollOrigins] isEqualToArray:self.outerOriginsAtPreview]) [self previewMovesWithRow];', '    if (![[self outerScrollOrigins] isEqualToArray:self.outerOriginsAtPreview]) [self.preview close];'),
    'the popover is not shown': (PREVIEW, '    self.shownTitle = title;\n    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxX];\n', '    self.shownTitle = title;\n'),
    'the popover is at another side': (PREVIEW, '    self.shownTitle = title;\n    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxX];', '    self.shownTitle = title;\n    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxY];'),
    'the popover stays at a click elsewhere': (PREVIEW, '    popover.behavior = NSPopoverBehaviorTransient;\n', ''),
    'the sample always begins commands with a backslash': (PREVIEW, '    NSString *text = [self sampleTextWithTeXCharacter:style.texOptions.texCharacter];', '    NSString *text = TSThemePreviewSample;'),
    'the sample is opaque whatever the theme': (PREVIEW, '    view.alphaValue = TSThemeWindowAlpha(colors, TSThemeSourceAlphaKey);\n', ''),
    'the sample has the opacity of Preview windows': (PREVIEW, 'TSThemeWindowAlpha(colors, TSThemeSourceAlphaKey)', 'TSThemeWindowAlpha(colors, TSThemePreviewAlphaKey)'),
    'the content of the popover has no layers': (PREVIEW, '    content.wantsLayer = YES;\n', ''),
    'the line with the insertion point is not shown': (PREVIEW, '    if (line.location != NSNotFound && lineScheme.activeLineAttributes.count > 0)\n', '    if (NO)\n'),
    'the line follows its setting': (PREVIEW, '    if (line.location != NSNotFound && lineScheme.activeLineAttributes.count > 0)\n', '    if (line.location != NSNotFound && lineScheme.activeLineAttributes.count > 0 && [NSUserDefaults.standardUserDefaults boolForKey:@"SyntaxColorEntryLine"])\n'),
    'the line goes with the block cursor': (PREVIEW, '    if (line.location != NSNotFound && lineScheme.activeLineAttributes.count > 0)\n', '    if (line.location != NSNotFound && lineScheme.activeLineAttributes.count > 0 && ![NSUserDefaults.standardUserDefaults boolForKey:@"BlockCursor"])\n'),
    'the matched braces are not shown': (PREVIEW, '        if (known.braceHighlightAttributes.count > 0) {', '        if (NO) {'),
    'the matched braces follow their setting': (PREVIEW, '        if (known.braceHighlightAttributes.count > 0) {', '        if (known.braceHighlightAttributes.count > 0 && [NSUserDefaults.standardUserDefaults boolForKey:@"CheckBraceEnabled"]) {'),
    'what the braces enclose is not shown': (PREVIEW, '        if (known.contentHighlightAttributes.count > 0)', '        if (NO)'),
    'what the braces enclose follows its setting': (PREVIEW, '        if (known.contentHighlightAttributes.count > 0)', '        if (known.contentHighlightAttributes.count > 0 && [NSUserDefaults.standardUserDefaults boolForKey:@"HighlightContentEnabled"])'),
    'only the opening brace is matched': (PREVIEW, '            [layout addTemporaryAttributes:known.braceHighlightAttributes forCharacterRange:NSMakeRange(NSMaxRange(enclosed) - 1, 1)];\n', ''),
    'the popover asks for the whole sample on any screen': (PREVIEW, '    NSSize room = screen == nil ? full : [', '    NSSize room = screen != nil ? full : ['),
    'a legacy scroller hides the last line': (PREVIEW, '        popover = NSMakeSize(MIN(frame.width, room.width), MIN(frame.height, room.height));', '        (void)frame;'),
    'the scroll view uses another scroller style': (PREVIEW, '        scroll.scrollerStyle = scrollerStyle;\n', '        scroll.scrollerStyle = scrollerStyle == NSScrollerStyleLegacy ? NSScrollerStyleOverlay : NSScrollerStyleLegacy;\n'),
    'the popover is limited to the right side of the row': (PREVIEW, 'MAX(NSMaxX(visible) - NSMaxX(anchor), NSMinX(anchor) - NSMinX(visible))', '(NSMaxX(visible) - NSMaxX(anchor))'),
    'a sample larger than the room does not scroll': (PREVIEW, '        scroll.documentView = sample;\n        [content addSubview:scroll];', '        [content addSubview:sample];'),
    'the selected word is not shown': (PREVIEW, '        [layout addTemporaryAttributes:selection forCharacterRange:selected];\n', ''),
    'the reverse sync is not marked': (PREVIEW, '        [layout addTemporaryAttributes:marked forCharacterRange:synced];\n', ''),
    'the mark of the reverse sync keeps the theme\'s text color': (PREVIEW, 'NSForegroundColorAttributeName: markText}', 'NSForegroundColorAttributeName: [support opaqueColorForKey:@"EditorText" fromDictionary:colors isWindowDark:dark]}'),
    'the mark of the reverse sync is never underlined': (PREVIEW, '            marked[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleThick);\n', ''),
    'the mark of the reverse sync is underlined in another color': (PREVIEW, '            marked[NSUnderlineColorAttributeName] = markText;\n', '            marked[NSUnderlineColorAttributeName] = NSColor.redColor;\n'),
    'the mark of the reverse sync is not compared with the active line': (PREVIEW, '\n            || TSReverseSyncMarkIsNear(mark, lineScheme.activeLineAttributes[NSBackgroundColorAttributeName])', ''),
    'the mark of the reverse sync is not compared with the background': (PREVIEW, 'if (TSReverseSyncMarkIsNear(mark, [support opaqueColorForKey:@"EditorBackground" fromDictionary:colors isWindowDark:dark])\n            ||', 'if ('),
    'the sample shows the marks of every invisible character the settings show': (PREVIEW, '    layout.alwaysShowsTabMarker = YES;\n', '    layout.alwaysShowsTabMarker = YES;\n    [layout setInvisibleCharactersEnabled:YES];\n'),
    'the tab has no marker unless invisible characters are shown': (PREVIEW, '    layout.alwaysShowsTabMarker = YES;\n', ''),
    'the marker of the tab in the text color': (PREVIEW, '    layout.invisibleCharacterColor = [[TSColorSupport sharedInstance] opaqueColorForKey:@"EditorInvisibleChar" fromDictionary:colors isWindowDark:dark];\n', ''),
    'the marker of the tab in the theme\'s text color': (PREVIEW, 'opaqueColorForKey:@"EditorInvisibleChar" fromDictionary:colors isWindowDark:dark]', 'opaqueColorForKey:@"EditorText" fromDictionary:colors isWindowDark:dark]'),
    'the sample in a layout manager without markers': (PREVIEW, '    TSLayoutManager *layout = [TSLayoutManager new];\n    layout.alwaysShowsTabMarker = YES;\n    layout.invisibleCharacterColor = [[TSColorSupport sharedInstance] opaqueColorForKey:@"EditorInvisibleChar" fromDictionary:colors isWindowDark:dark];\n',
                                                         '    NSLayoutManager *layout = [NSLayoutManager new];\n'),
    'no syntax colors': (PREVIEW, '        [[[TSSyntaxHighlighter alloc] initWithTextView:view scanner:scanner scheme:scheme] highlightWholeText];\n', ''),
    'the sample font at a size of its own': (PREVIEW, '    NSFont *source = style.font ?: [NSFont userFontOfSize:12] ?: [NSFont systemFontOfSize:12];', '    NSFont *source = [style.font ?: [NSFont userFontOfSize:12] ?: [NSFont systemFontOfSize:12] fontWithSize:12];'),
    'the sample font at any size': (PREVIEW, '    NSFont *font = source.pointSize > largest ?', '    NSFont *font = NO ?'),
    'the sample font capped at another size': (PREVIEW, '    NSFont *font = source.pointSize > largest ?', '    NSFont *font = source.pointSize > largest + 12 ?'),
    'the sample can be selected': (PREVIEW, '    view.selectable = NO;\n', ''),
    'every theme as a light window shows it': (SETTINGS, '        if (TSAdvancedFindAppearanceIsDark(known)) style = [TSAdvancedFindFieldStyle styleForTheme:colors dark:YES];\n', ''),
    'a click on the eye leaves the keyboard where it was': (LIST, '    if (table.window.firstResponder != table) [table.window makeFirstResponder:table];\n', ''),
    'the sample follows the syntax coloring setting': (DELEGATE, '    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark];\n    // TeX-aware', '    TSSyntaxColorScheme *scheme = style.scheme;\n    // TeX-aware'),
    'the sample follows the setting of \\index': (DELEGATE, 'TSSourceScannerOptions(scheme, YES, YES, NO, texAwareSpelling)', 'TSSourceScannerOptions(scheme, YES, [SUD boolForKey:IndexColorStartKey], NO, texAwareSpelling)'),
    'the sample follows the setting of \\footnote': (DELEGATE, '    sourceOptions.colorsFootnote = YES;\n', ''),
    'the application gives the style of the window\'s theme for every theme': (DELEGATE, '        return TSSourceSampleStyleForTheme(theme, dark);', '        return TSSourceSampleStyleForTheme(dark ? darkColors : liteColors, dark);'),
    'the sample has the scanner options of the Advanced Find fields': (DELEGATE, 'texOptions:sourceOptions font:', 'texOptions:style.texOptions font:'),
    'the sample follows the setting of expl3': (DELEGATE, 'TSSourceScannerOptions(scheme, YES, YES, NO, texAwareSpelling)', 'TSSourceScannerOptions(scheme, [SUD boolForKey:expl3SyntaxColoringKey], YES, NO, texAwareSpelling)'),
    'the sample follows the setting of fullwidth characters': (DELEGATE, '    sourceOptions.marksFullwidthSymbols = [scheme', '    sourceOptions.marksFullwidthSymbols = [SUD boolForKey:HighlightFullwidthSymbolsKey] && [scheme'),
    'fullwidth characters are not marked in the sample': (DELEGATE, '    sourceOptions.marksFullwidthSymbols = [scheme attributesForRole:TSSyntaxRoleFullwidthSymbol].count > 0;\n', '    sourceOptions.marksFullwidthSymbols = NO;\n'),
    'with the yen sign, \\index is not known': (SCANNER, '[commandName isEqualToString:@"\\\\index"]', '[commandString isEqualToString:@"\\\\index"]'),
    'with the yen sign, \\footnote is not known': (SCANNER, '[commandName isEqualToString:@"\\\\footnote"]', '[commandString isEqualToString:@"\\\\footnote"]'),
    'TeX-aware spelling is taken for off': (DELEGATE, "    BOOL texAwareSpelling = [SUD boolForKey:TSTeXAwareSpellCheckingKey] && g_texChar == '\\\\';", '    BOOL texAwareSpelling = NO;'),
}


def themes_folder(folder):
    """TeXShop's themes, six more so that the list scrolls, and a dark one with a selection color of its own."""
    shutil.copytree(THEMES, folder)
    lite = plistlib.loads((THEMES / 'LiteTheme.plist').read_bytes())
    for n in range(1, 7):
        (folder / f'Extra {n}.plist').write_bytes(plistlib.dumps(dict(lite, Title=f'Extra {n}')))
    dark = plistlib.loads((THEMES / 'DarkTheme.plist').read_bytes())
    own = dict(dark, Title='OwnSelection', EditorSelection=[0.5, 0.25, 0.125, 1.0], EditorSelectionUsesSystemColor=False)
    (folder / 'OwnSelection.plist').write_bytes(plistlib.dumps(own))
    return folder


def build(text, tmp):
    src = tmp / 'src'
    for path in (LIST, PREVIEW, SCANNER):
        target = src / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text[path], encoding='utf-8')
    delegate = text[DELEGATE]
    style = delegate[delegate.index('// BEGIN Advanced Find field style'):delegate.index('// END Advanced Find field style')]
    owner = '\n'.join(method(text[SETTINGS], signature) for signature in (STYLE_METHOD,)) + '\n'
    settings = '\n'.join(method(text[SETTINGS], signature) for signature in SETTINGS_METHODS) + '\n'
    include = tmp / 'include'
    include.mkdir()
    (include / 'ThemeQuickLookStyle.inc').write_text(style, encoding='utf-8')
    (include / 'ThemeQuickLookOwner.inc').write_text(owner, encoding='utf-8')
    (include / 'ThemeQuickLookSettings.inc').write_text(settings, encoding='utf-8')
    probe = tmp / 'probe'
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(include), '-I', str(ROOT / 'Tests'), *include_args(ROOT),
                            str(ROOT / 'Tests/ThemeQuickLook.m'), str(src / LIST), str(src / PREVIEW), str(src / SCANNER), *(str(ROOT / path) for path in UNCHANGED),
                            '-o', str(probe)], capture_output=True, text=True)
    if built.returncode:
        sys.exit('ERROR: the probe was not built\n' + built.stderr)
    return probe, style, owner + settings


NARROW_SCREENS = [(800, 560, 'overlay'), (640, 440, 'legacy')]


def run(probe, tmp, command, *arguments):
    home = tmp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True, exist_ok=True)
    scratch = tmp / 'tmp'
    scratch.mkdir(exist_ok=True)
    folder = themes_folder(tmp / '-'.join(['Themes', command, *(str(a) for a in arguments if not isinstance(a, Path))]))
    env = dict(os.environ, CFFIXED_USER_HOME=str(home), HOME=str(home), TMPDIR=str(scratch) + '/')
    return subprocess.run([str(probe), command, str(folder), str(THEMES), str(STRINGS), *map(str, arguments)], capture_output=True, text=True, timeout=300, env=env)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--pictures', type=Path)
    parser.add_argument('themes', nargs='*', type=Path)
    args = parser.parse_args()
    text = {path: (ROOT / path).read_text(encoding='utf-8') for path in (LIST, PREVIEW, SETTINGS, DELEGATE, SCANNER)}
    with tempfile.TemporaryDirectory(prefix='texshop-theme-quick-look-') as name:
        tmp = Path(name)
        probe, style, owner = build(text, tmp)
        verify_embedded(style + owner, [('complete method:themeListStyleForColors', text[SETTINGS], method(text[SETTINGS], STYLE_METHOD)),
                                        ('statement span:Advanced Find field style', text[DELEGATE], style)]
                                       + [('complete method:' + signature.split('\n')[0], text[SETTINGS], method(text[SETTINGS], signature)) for signature in SETTINGS_METHODS])
        if args.pictures:
            args.pictures.mkdir(parents=True, exist_ok=True)
            themes = args.themes or [THEMES / f'{n}.plist' for n in ('LiteTheme', 'DarkTheme', 'SolarizedLite', 'Dracula')]
            result = run(probe, tmp, 'pictures', args.pictures.resolve(), *(theme.resolve() for theme in themes))
            print(result.stdout + result.stderr, end='')
            sys.exit(result.returncode)
        result = run(probe, tmp, 'test')
        print(result.stdout, end='')
        if result.returncode:
            sys.exit('FAIL: ' + (result.stderr.strip() or f'the probe stopped with status {result.returncode}'))
        # Narrow screens, where the sample scrolls in its popover, with either kind of scrollers.
        for width, height, style in NARROW_SCREENS:
            result = run(probe, tmp, 'test', width, height, style)
            if result.returncode:
                sys.exit(f'FAIL: on a screen of {width} x {height} points with {style} scrollers: ' + (result.stderr.strip() or f'the probe stopped with status {result.returncode}'))
            print(f'PASS: the same on a screen of {width} x {height} points with {style} scrollers, where the sample scrolls')
    if args.mutations:
        def mutate(item):
            label, (path, old, new) = item
            assert text[path].count(old) == 1, f'mutation cannot be made: {label}'
            with tempfile.TemporaryDirectory(prefix='texshop-theme-quick-look-') as name:
                tmp = Path(name)
                probe, _, _ = build(dict(text, **{path: text[path].replace(old, new)}), tmp)
                result = run(probe, tmp, 'test')
                # The capped font may leave the sample room on this screen: the narrow screens are where it scrolls.
                for width, height, style in NARROW_SCREENS:
                    if result.returncode != 0:
                        break
                    result = run(probe, tmp, 'test', width, height, style)
            failed = [line for line in result.stderr.splitlines() if line.startswith('FAIL')]
            return label, result, failed
        missed = []
        # Each mutation has its own folder, home and temporary files: four are built and run at a time.
        with ThreadPoolExecutor(max_workers=4) as pool:
            for label, result, failed in pool.map(mutate, MUTATIONS.items()):
                if result.returncode == 1 and failed:
                    print(f'PASS: mutation detected: {label}: {failed[0]}', flush=True)
                else:
                    missed.append(label)
                    print(f'FAIL: mutation not detected: {label} (status {result.returncode}) {result.stderr.strip()[-200:]}', flush=True)
        if missed:
            sys.exit('FAIL: mutations not detected: ' + ', '.join(missed))

if __name__ == '__main__':
    main()
