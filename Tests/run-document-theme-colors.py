#!/usr/bin/env python3
"""Each document draws with the colors of its own theme, whatever theme another document gets afterwards.

Documents may have themes of their own (Source › Theme). The colors a theme gives besides the syntax colors are kept by
each document: the highlight of matching braces and of the text between them, the mark of the reverse sync in the source,
the marks of the invisible characters, the colors of the images copied from the Preview and the mark of the sync in the
Preview. With two or three documents that get different themes one after another (Source › Theme, Default Theme, and a
change of the themes of Settings), light and dark, this checks for every document, after every change of another one:
- new highlights of the braces and of the text between them, in both parts of a split source, in a source that is not
  split and in the Experiment source, and those given again after the source is colored again;
- the mark of the reverse sync, also while another document changes its theme; a document that changes its own theme
  while it is marked shows the mark in the new theme's color, its text in black or white (not the text color of the
  system's selection), and the next click or key gives the selection back; a theme without the mark gets
  the built-in mark of the mode, as Settings shows; the text on every mark is drawn in black or white, whichever reads
  there (the one farther from the theme's text when both do), also where the theme's own text, syntax or background
  colors would not;
- the color handed to the layout managers of the source and of the Experiment source (also to one made later), the color
  the marks of invisible characters are drawn with, and the pixels of a view drawn into a bitmap;
- the colors of copied images and of the sync mark in the Preview that the document keeps; a theme without them gives
  the colors Settings shows for it; a document opened without its source (a PDF by itself) takes those of the
  appearance the application changes to, before its hidden source window has it, and a document with its source leaves
  that to the source.
The sources are also read: the reverse sync marks the document it shows, the Preview takes its colors from its document
and tells it when it changes between light and dark, and no theme color is a variable of the whole application any more.

Production code, unchanged: -changeColorsUsingDictionary:, -changeColorsFromNotification:, -changeColors:,
-applyReverseSyncColorToTextView:, -applyInvisibleCharacterColor, -applyPreviewColorsFromDictionary:dark:,
-previewDidChangeEffectiveAppearance, -applySourceSelectionColorToTextView: and -endReverseSyncSelection
(TSDocument-Color.m); -themeColorsForDark:, -sourceIsDark, -setWindowTheme: and
-reloadWindowTheme (TSDocument-WindowTheme.m); -highlightContent:, -highlightBracesAt:, -textSelectionYellow and
-setTextSelectionYellow: (TSDocument.m); -braceHighlightFits:inTextView: and -restoreBraceHighlightsIn:range:
(TSDocument-Syntax.m); -highlightExperimentBracesAt:, -highlightExperimentContent: and
-applyExperimentInvisibleCharacters (TSDocument-ExperimentSource.m); TSSyntaxColorScheme.m, the color look-ups of
TSColorSupport.m, TSReverseSyncMark.h, TSLayoutManager.m and TSAdvancedFindHighlights.m. They run on a small stand-in
for TSDocument.

Stand-ins, and what the real ones do: TSWindowThemeColors() reads a theme from a table instead of the Themes folder;
-colorizeVisibleAreaInTextView: and -colorizeExperimentSource remove the colors of the whole text and call the production
-restoreBraceHighlightsIn:range:, as the real coloring does for the visible text after it has colored it;
-updateExperimentThemeColors and -followThemeWithPreviewAppearance (the Experiment views and the Appearance of the
Preview) do nothing; -endWindowThemePreview does nothing, as no Theme menu shows a theme before it is chosen here;
the Previews are views that only count -updatePreviewPaperColor. The reverse sync itself (SyncTeX,
the search of the older sync methods, ConTeXt) is not run: its marking call is read in the sources. Windows are made but
never ordered on screen.

--mutation NAME breaks a production line, and a check must fail.
"""
import argparse, plistlib, re, subprocess, sys, tempfile
from pathlib import Path
from mutation_outcome import broken, replace_counted, require_failed_check
from production_fragments import method
from source_tree import include_args, source_file

ROOT = Path(__file__).resolve().parents[1]
COLOR = 'Sources/Editor/TSDocument-Color.m'
WINDOW = 'Sources/Editor/TSDocument-WindowTheme.m'
DOCUMENT = 'Sources/Document/TSDocument.m'
SYNTAX = 'Sources/Editor/TSDocument-Syntax.m'
EXPERIMENT = 'Sources/Editor/TSDocument-ExperimentSource.m'
SUPPORT = 'Sources/Editor/TSColorSupport.m'
SCHEME = 'Sources/Syntax/TSSyntaxColorScheme.m'
LAYOUT = 'Sources/Editor/TSLayoutManager.m'
SYNCTEX = 'Sources/Sync/TSDocument-SyncTeX.m'
SYNCOLD = 'Sources/Sync/TSDocument-SyncOld.m'
CONTEXT = 'Sources/Sync/TSDocument-SyncConTeXt.m'
PDFKIT = 'Sources/Preview/MyPDFKitView.m'
PDFVIEW = 'Sources/Preview/MyPDFView.m'
GLOBALS_H = 'Sources/App/globals.h'
GLOBALS_M = 'Sources/App/globals.m'
TEXTVIEW = 'Sources/Editor/TSTextView.m'
MARK = 'Sources/Editor/TSReverseSyncMark.h'

# TSTestLastThemed is the document whose theme was applied last, and TSTestLastInvisibleColor its color of the invisible
# characters: what a variable of the whole application would hold.
MUTATIONS = {
    'content-highlight-of-last-themed': [(DOCUMENT, 'NSDictionary *contentHighlight = self.syntaxColorScheme.contentHighlightAttributes ?: @{};',
                                          'NSDictionary *contentHighlight = TSTestLastThemed.syntaxColorScheme.contentHighlightAttributes ?: @{};')],
    'brace-highlight-of-last-themed': [(DOCUMENT, 'NSDictionary *braceHighlight = self.syntaxColorScheme.braceHighlightAttributes ?: @{};',
                                        'NSDictionary *braceHighlight = TSTestLastThemed.syntaxColorScheme.braceHighlightAttributes ?: @{};')],
    'restored-content-of-last-themed': [(SYNTAX, 'NSDictionary *contentHighlight = self.syntaxColorScheme.contentHighlightAttributes;',
                                         'NSDictionary *contentHighlight = TSTestLastThemed.syntaxColorScheme.contentHighlightAttributes;')],
    'restored-braces-of-last-themed': [(SYNTAX, 'NSDictionary *braceHighlight = self.syntaxColorScheme.braceHighlightAttributes;',
                                        'NSDictionary *braceHighlight = TSTestLastThemed.syntaxColorScheme.braceHighlightAttributes;')],
    'experiment-content-of-last-themed': [(EXPERIMENT, '(self.syntaxColorScheme.contentHighlightAttributes ?: @{})',
                                           '(TSTestLastThemed.syntaxColorScheme.contentHighlightAttributes ?: @{})')],
    'experiment-braces-of-last-themed': [(EXPERIMENT, '(self.syntaxColorScheme.braceHighlightAttributes ?: @{})',
                                          '(TSTestLastThemed.syntaxColorScheme.braceHighlightAttributes ?: @{})')],
    'reverse-sync-of-last-themed': [(COLOR, '    NSColor *color = self.reverseSyncColor;\n', '    NSColor *color = TSTestLastThemed.reverseSyncColor;\n')],
    # A source marked by the reverse sync keeps the color of the theme it had.
    'mark-keeps-former-theme': [(COLOR, '        [self applySourceSelectionColorToTextView: view];\n        if ([self textSelectionYellow] && view == self.reverseSyncTextView)\n            [self applyReverseSyncColorToTextView: view];\n',
                                 '        if (!([self textSelectionYellow] && view == self.reverseSyncTextView))\n            [self applySourceSelectionColorToTextView: view];\n')],
    'invisible-of-last-themed': [(LAYOUT, '#import "TSInvisibleCharacters.h"\n', '#import "TSInvisibleCharacters.h"\nextern NSColor *TSTestLastInvisibleColor;\n'),
                                 (LAYOUT, ': self.invisibleCharacterColor ?: NSColor.textColor};', ': TSTestLastInvisibleColor ?: NSColor.textColor};')],
    'invisible-not-handed-over': [(COLOR, '        layoutManager.invisibleCharacterColor = color;\n', '')],
    'invisible-not-in-experiment': [(COLOR, '    if (scrapTextView) [views addObject: scrapTextView];\n', '')],
    'invisible-not-in-second-part': [(COLOR, '    if (textView2) [views addObject: textView2];\n    if (scrapTextView) [views addObject: scrapTextView];\n',
                                      '    if (scrapTextView) [views addObject: scrapTextView];\n')],
    'invisible-not-applied-with-theme': [(COLOR, '    self.invisibleCharacterColor = myColor;\n    [self applyInvisibleCharacterColor];\n', '    self.invisibleCharacterColor = myColor;\n')],
    'new-experiment-layout-uncolored': [(EXPERIMENT, '    [self applyInvisibleCharacterColor];\n    [layoutManager setInvisibleCharactersEnabled:invisibleCharactersShowing];\n',
                                         '    [layoutManager setInvisibleCharactersEnabled:invisibleCharactersShowing];\n')],
    'invisible-color-not-redrawn': [(COLOR, '        layoutManager.invisibleCharacterColor = color;\n        view.needsDisplay = YES;\n', '        layoutManager.invisibleCharacterColor = color;\n')],
    'same-invisible-color-redrawn': [(COLOR, '        if (shown == color || [shown isEqual: color])\n            continue;\n', '')],
    'image-foreground-not-kept': [(COLOR, '    self.imageForegroundColor = foreground;\n', '')],
    'image-background-not-kept': [(COLOR, '    self.imageBackgroundColor = [colors colorForKey: @"ImageBackground"', '    (void)[colors colorForKey: @"ImageBackground"')],
    'transparent-image-text': [(COLOR, '    if (foreground != nil && foreground.alphaComponent == 0)\n        foreground = [foreground colorWithAlphaComponent: 1];\n', '')],
    'preview-sync-not-kept': [(COLOR, '    self.previewDirectSyncColor = [colors colorForKey: @"PreviewDirectSync"', '    (void)[colors colorForKey: @"PreviewDirectSync"')],
    # A color the theme does not have is none, not the one Settings shows.
    'missing-preview-colors-none': [(COLOR, '    self.imageBackgroundColor = [colors colorForKey: @"ImageBackground" fromDictionary: colorDictionary isWindowDark: withDarkColors];\n    self.previewDirectSyncColor = [colors colorForKey: @"PreviewDirectSync" fromDictionary: colorDictionary isWindowDark: withDarkColors];\n',
                                     '    self.imageBackgroundColor = [colors colorAndAlphaFromDictionary: colorDictionary andKey: @"ImageBackground"];\n    self.previewDirectSyncColor = [colors colorAndAlphaFromDictionary: colorDictionary andKey: @"PreviewDirectSync"];\n')],
    # A PDF opened by itself keeps the Preview's colors of the appearance it was opened in.
    'pdf-alone-keeps-appearance': [(COLOR, '    BOOL dark = [NSApp.effectiveAppearance.name isEqualToString: NSAppearanceNameDarkAqua];\n    [self applyPreviewColorsFromDictionary: [self themeColorsForDark: dark] dark: dark];\n', '')],
    # It asks the hidden source window, which may not have the new appearance yet.
    'pdf-alone-asks-hidden-source': [(COLOR, '    BOOL dark = [NSApp.effectiveAppearance.name isEqualToString: NSAppearanceNameDarkAqua];\n', '    BOOL dark = [self sourceIsDark];\n')],
    # The text on the mark keeps its own colors, which may not read there.
    'mark-text-keeps-own-colors': [(COLOR, '    self.reverseSyncTextColor = TSReverseSyncMarkTextColor(myColor, text);\n', '    self.reverseSyncTextColor = nil;\n')],
    # ... or is the one of black and white that reads worse.
    'mark-text-wrong-end': [(MARK, '    return (ofMark + 0.05) / 0.05 >= 1.05 / (ofMark + 0.05) ? NSColor.blackColor : NSColor.whiteColor;\n', '    return (ofMark + 0.05) / 0.05 >= 1.05 / (ofMark + 0.05) ? NSColor.whiteColor : NSColor.blackColor;\n')],
    # ... or, when both read, the one like the text around it, which may then look the same on a mark like the background.
    'mark-text-like-text': [(MARK, '    if (blackReads && whiteReads)\n', '    if (NO)\n')],
    # The mark does not take the color chosen for its text.
    'mark-text-not-applied': [(COLOR, '        attributes[NSForegroundColorAttributeName] = textColor;\n', '        (void)textColor;\n')],
    # A mark of the color of the background: not underlined, or every mark underlined; underlined in another color.
    'mark-not-underlined': [(COLOR, '    self.reverseSyncNearBackground = TSReverseSyncMarkIsNear(myColor, background);\n', '    self.reverseSyncNearBackground = NO;\n')],
    'mark-always-underlined': [(COLOR, '    self.reverseSyncNearBackground = TSReverseSyncMarkIsNear(myColor, background);\n', '    self.reverseSyncNearBackground = YES;\n')],
    # The shared decision of how near a color is: none near, or all.
    'mark-never-near': [(MARK, '    return sqrt(pow(lab[0][0] - lab[1][0], 2) + pow(lab[0][1] - lab[1][1], 2) + pow(lab[0][2] - lab[1][2], 2)) < 20;\n', '    return NO;\n')],
    'mark-always-near': [(MARK, '    return sqrt(pow(lab[0][0] - lab[1][0], 2) + pow(lab[0][1] - lab[1][1], 2) + pow(lab[0][2] - lab[1][2], 2)) < 20;\n', '    return YES;\n')],
    # The highlight of the active line: not compared, or its underline kept while the highlight is off or the block
    # cursor takes its place, or not looked at again when either is turned on or off.
    'active-line-not-compared': [(COLOR, '    self.reverseSyncNearActiveLine = TSReverseSyncMarkIsNear(myColor, self.EntryColorAttribute[NSBackgroundColorAttributeName]);\n',
                                  '    self.reverseSyncNearActiveLine = NO;\n')],
    'active-line-off-underlined': [(COLOR, '(self.reverseSyncNearActiveLine && self.syntaxcolorEntry && !self.blockCursor)', '(self.reverseSyncNearActiveLine && !self.blockCursor)')],
    'block-cursor-underlined': [(COLOR, '(self.reverseSyncNearActiveLine && self.syntaxcolorEntry && !self.blockCursor)', '(self.reverseSyncNearActiveLine && self.syntaxcolorEntry)')],
    'refresh-does-nothing': [(COLOR, '    if (![self textSelectionYellow] || marked == nil)\n        return;\n    [self applySourceSelectionColorToTextView: marked];',
                              '    if (YES)\n        return;\n    [self applySourceSelectionColorToTextView: marked];')],
    'entry-toggle-no-refresh': [(DOCUMENT, '       self.blockCursor = NO;\n    [self refreshReverseSyncMark];\n', '       self.blockCursor = NO;\n')],
    'block-toggle-no-refresh': [(DOCUMENT, '       self.syntaxcolorEntry = YES;\n    [self refreshReverseSyncMark];\n', '       self.syntaxcolorEntry = YES;\n')],
    # Another change of the selection (Select All from the menu): the mark stays; all the matches of a search, the first
    # the sync's, keep it; the sync's own selections end it; a second sync keeps the first one's selection; the selection
    # the sync ends with is never taken; the change is not passed on.
    'select-all-keeps-mark': [(COLOR, '    if (ranges.count != 1 || !NSEqualRanges(ranges.firstObject.rangeValue, self.reverseSyncRange))\n        [self endReverseSyncSelection];',
                               '    if (ranges.count != 1 || !NSEqualRanges(ranges.firstObject.rangeValue, self.reverseSyncRange))\n        ;')],
    'multiple-ranges-keep-mark': [(COLOR, '    if (ranges.count != 1 || !NSEqualRanges(ranges.firstObject.rangeValue, self.reverseSyncRange))',
                                   '    if (!NSEqualRanges(ranges.firstObject.rangeValue, self.reverseSyncRange))')],
    'sync-selection-ends-mark': [(COLOR, '    if (![self textSelectionYellow] || aTextView == nil || aTextView != self.reverseSyncTextView\n        || self.reverseSyncRange.location == NSNotFound)',
                                  '    if (![self textSelectionYellow] || aTextView == nil || aTextView != self.reverseSyncTextView)')],
    'sync-keeps-former-range': [(DOCUMENT, '\tself.reverseSyncRange = NSMakeRange(NSNotFound, 0);\n', '')],
    'never-settled': [(DOCUMENT, '\t\tdispatch_async(dispatch_get_main_queue(), ^{ [marking settleReverseSyncRange]; });\n', '\t\t(void)marking;\n')],
    # A line the source no longer has: the selection there is marked; or the sync goes to the line as before.
    'missing-line-marked': [(COLOR, '    if ([self lineRange: line].length == 0) {\n        [self endReverseSyncSelection];\n        return;\n    }\n', '')],
    # Select All in the source: the mark stays when it is on all the text already.
    'select-all-keeps-whole-mark': [(TEXTVIEW, '\tif ([self.document textSelectionYellow])\n\t\t[self.document endReverseSyncSelection];\n\t[super selectAll:sender];',
                                     '\t[super selectAll:sender];')],
    'synctex-to-line-as-before': [(SYNCTEX, '[newDocument reverseSyncToLine: line];', '[newDocument toLine: line];')],
    'context-marks-missing-line': [(CONTEXT, '    if (myLineRange.length == 0)\n        // A line', '    if (NO)\n        // A line')],
    'context-marks-before-line': [(CONTEXT, '    NSWindow *myTextWindow = [newDocument textWindow];\n\n    myLineRange', '    NSWindow *myTextWindow = [newDocument textWindow];\n    [newDocument setTextSelectionYellow: YES];\n\n    myLineRange')],
    'syncold-to-line-as-before': [(SYNCOLD, '[newDocument reverseSyncToLine: line];', '[newDocument toLine: line];')],
    'selection-change-not-passed': [(DOCUMENT, '\t[self reverseSyncSelectionDidChangeIn: [inNotification object]];\n', '')],
    'underline-in-other-color': [(COLOR, 'attributes[NSUnderlineColorAttributeName] = textColor ?: NSColor.textColor;', 'attributes[NSUnderlineColorAttributeName] = NSColor.redColor;')],
    # The underline stays on the selection after the mark ends, on a mark kept into a theme whose mark differs from its
    # background, and on a part of a split marked before when another part is marked.
    'underline-stays-on-selection': [(COLOR, '    if (selected[NSUnderlineStyleAttributeName] != nil || selected[NSUnderlineColorAttributeName] != nil) {', '    if (NO) {')],
    'underline-stays-on-earlier-part': [(DOCUMENT, '\t\t[self applySourceSelectionColorToTextView: marked];\n', '\t\tTSThemeSetSelectionColor(marked, self.sourceSelectionColor);\n')],
    # A document with its source takes them from the Preview too, twice for one change.
    'preview-recolors-every-document': [(COLOR, '    if (! skipTextWindow)\n        return;\n    // The hidden source window', '    // The hidden source window')],
    'pdfkit-appearance-not-told': [(PDFKIT, '    [self updateDarkModeInversion];\n    [self.myDocument previewDidChangeEffectiveAppearance];\n', '    [self updateDarkModeInversion];\n')],
    'image-view-appearance-not-told': [(PDFVIEW, '\t[self updateImageAppearance];\n\t[self.myDocument previewDidChangeEffectiveAppearance];\n', '\t[self updateImageAppearance];\n')],
    # Read in the sources.
    'synctex-marks-with-own-document': [(SYNCTEX, '[newDocument applyReverseSyncColorToTextView: myTextView];', '[self applyReverseSyncColorToTextView: myTextView];')],
    'search-sync-marks-with-own-document': [(SYNCOLD, '[newDocument applyReverseSyncColorToTextView: myTextView];', '[self applyReverseSyncColorToTextView: myTextView];')],
    'context-marks-with-own-document': [(CONTEXT, '[newDocument applyReverseSyncColorToTextView: myTextView];', '[self applyReverseSyncColorToTextView: myTextView];')],
    'preview-search-marks-with-own-document': [(PDFKIT, '[(foundIndex == 0 ? self.myDocument : newDocument) applyReverseSyncColorToTextView: myTextView];',
                                                '[self.myDocument applyReverseSyncColorToTextView: myTextView];')],
    'application-wide-color-again': [(GLOBALS_H, 'extern NSDictionary *liteColors;', 'extern NSColor *ReverseSyncColor;\nextern NSDictionary *liteColors;')],
}
parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()

PATHS = (MARK, COLOR, WINDOW, DOCUMENT, SYNTAX, EXPERIMENT, SUPPORT, SCHEME, LAYOUT, SYNCTEX, SYNCOLD, CONTEXT, PDFKIT, PDFVIEW, GLOBALS_H, GLOBALS_M, TEXTVIEW)
text = {}
for path in PATHS:
    data = (ROOT / path).read_bytes()
    try:
        text[path] = data.decode('utf-8')
    except UnicodeDecodeError:
        text[path] = data.decode('latin1')
if args.mutation:
    for path, old, new in MUTATIONS[args.mutation]:
        text[path] = replace_counted(text[path], old, new, args.mutation)

failures = []


def live(source):
    """The source without its comments (string literals are kept)."""
    out, i, n = [], 0, len(source)
    while i < n:
        if source.startswith('/*', i):
            end = source.find('*/', i + 2)
            i = n if end < 0 else end + 2
        elif source.startswith('//', i):
            end = source.find('\n', i)
            i = n if end < 0 else end
        elif source[i] == '"':
            end = i + 1
            while end < n and source[end] != '"' and source[end] != '\n':
                end += 2 if source[end] == '\\' else 1
            out.append(source[i:end + 1])
            i = end + 1
        else:
            out.append(source[i])
            i += 1
    return ''.join(out)


def check_sources():
    # No theme color is a variable of the whole application: every color variable of globals.h but the two themes of
    # Settings, which all documents without a theme of their own share, has gone, here and where it was used.
    former = ('InvisibleColor', 'ReverseSyncColor', 'highlightBracesColorDict', 'highlightContentColorDict', 'ImageForegroundColor',
              'ImageBackgroundColor', 'PreviewDirectSyncColor')
    for path in (GLOBALS_H, GLOBALS_M):
        code = live(text[path])
        declared = re.findall(r'^\s*(?:extern\s+)?NS(?:Color|Dictionary)\s*\*\s*(\w+)\s*(?:=[^;]*)?;', code, re.M)
        colors = [name for name in declared if re.search(r'color', name, re.I)]
        if sorted(set(colors)) != ['darkColors', 'liteColors']:
            failures.append(f'{path} declares the colors {sorted(set(colors))}: only the themes of Settings are shared by all documents')
    for path in sorted((ROOT / 'Sources').rglob('*.[mh]')):
        relative = str(path.relative_to(ROOT))
        code = live(text[relative] if relative in text else path.read_text(encoding='latin1'))
        for name in former:
            if re.search(r'\b%s\b' % name, code):
                failures.append(f'{relative} still uses {name}, a color of the whole application')
    # The reverse sync marks the selection in the color of the document it shows, which may be another than the one
    # whose Preview was clicked.
    for path, call in ((SYNCTEX, '[newDocument applyReverseSyncColorToTextView: myTextView];'),
                       (SYNCOLD, '[newDocument applyReverseSyncColorToTextView: myTextView];'),
                       (CONTEXT, '[newDocument applyReverseSyncColorToTextView: myTextView];'),
                       (PDFKIT, '[(foundIndex == 0 ? self.myDocument : newDocument) applyReverseSyncColorToTextView: myTextView];')):
        code = live(text[path])
        if code.count(call) != 1 or len(re.findall(r'applyReverseSyncColorToTextView', code)) != 1:
            failures.append(f'{path}: the reverse sync does not mark the selection with the color of the document it shows')
    # The Preview takes the colors of copied images and of its sync mark from its own document.
    for path, uses in ((PDFKIT, ('self.myDocument.imageBackgroundColor', 'self.myDocument.imageForegroundColor', 'self.myDocument.previewDirectSyncColor')),
                       (PDFVIEW, ('self.myDocument.imageBackgroundColor', 'self.myDocument.imageForegroundColor'))):
        code = live(text[path])
        for use in uses:
            if use not in code:
                failures.append(f'{path} does not read {use}')
    # A reverse sync that finds no text on its line goes to the line only if the source has it.
    for path in (SYNCTEX, SYNCOLD):
        code = live(text[path])
        if '[newDocument reverseSyncToLine: line];' not in code or 'toLine:' in code:
            failures.append(f'{path}: the reverse sync goes to a line without asking whether the source has it')
    # ConTeXt finds the line first, and marks and selects it only if the source has it; else it ends the mark.
    code = live(text[CONTEXT])
    steps = ['myLineRange = [newDocument lineRange: theLine];', 'if (myLineRange.length == 0)', '[newDocument endReverseSyncSelection];',
             'else {', '[newDocument setTextSelectionYellow: YES];', '[newDocument applyReverseSyncColorToTextView: myTextView];',
             '[myTextView setSelectedRange: myLineRange];', '[myTextView scrollRangeToVisible: myLineRange];']
    start = code.find(steps[0])
    body = code[start:code.find('return YES;', start)] if start >= 0 else ''
    places, at = [], 0
    for step in steps:
        at = body.find(step, at)
        places.append(at)
        if at < 0:
            break
    if -1 in places or code.count('setTextSelectionYellow: YES') != 1 or body.count('setSelectedRange:') != 1:
        failures.append(f'{CONTEXT}: the ConTeXt sync marks or selects a line the source does not have')
    # A change of the selection of the source reaches the mark; so does turning the highlight of the active line or the
    # block cursor on or off.
    code = live(text[DOCUMENT])
    for start, call in (('- (void)textViewDidChangeSelection:(NSNotification *)inNotification', '[self reverseSyncSelectionDidChangeIn: [inNotification object]];'),
                        ('- (IBAction)toggleSyntaxColorEntry:sender', '[self refreshReverseSyncMark];'),
                        ('- (IBAction)toggleBlockCursor:sender', '[self refreshReverseSyncMark];')):
        at = code.find(start)
        body = code[at:code.find('\n}', at)] if at >= 0 else ''
        if call not in body:
            failures.append(f'{DOCUMENT}: {start.split(")")[1].split(":")[0]} does not call {call}')
    # A Preview that changes between light and dark tells its document, which recolors itself if nothing else does.
    for path in (PDFKIT, PDFVIEW):
        code = live(text[path])
        start = code.find('- (void)viewDidChangeEffectiveAppearance')
        body = code[start:code.find('\n}', start)] if start >= 0 else ''
        if '[self.myDocument previewDidChangeEffectiveAppearance];' not in body:
            failures.append(f'{path}: a change between light and dark does not reach the colors of the document')


check_sources()

change_colors = '\n'.join(method(text[COLOR], s) for s in [
    '- (void) applySourceSelectionColorToTextView: (NSTextView *)aTextView', '- (void) applyReverseSyncColorToTextView: (NSTextView *)aTextView',
    '- (void) applyInvisibleCharacterColor', '- (void) applyPreviewColorsFromDictionary: (NSDictionary *)colorDictionary dark: (BOOL)withDarkColors',
    '- (void) previewDidChangeEffectiveAppearance', '- (void) endReverseSyncSelection', '- (void) refreshReverseSyncMark',
    '- (void) reverseSyncSelectionDidChangeIn: (NSTextView *)aTextView', '- (void) settleReverseSyncRange',
    '- (void) reverseSyncToLine: (NSInteger)line', '- (void)changeColors: (BOOL)toDark;',
    '- (void) changeColorsUsingDictionary: (NSDictionary *)colorDictionary', '- (void) changeColorsFromNotification:(NSNotification *)notification'])
window_theme = '\n'.join(method(text[WINDOW], s) for s in [
    '- (NSDictionary *) themeColorsForDark: (BOOL)dark', '- (BOOL) sourceIsDark', '- (void) setWindowTheme: (NSString *)title',
    '- (NSDictionary *) reloadWindowTheme'])
document = '\n'.join(method(text[DOCUMENT], s) for s in [
    '- (void)highlightContent:(NSString*)range', '- (void)highlightBracesAt:(NSArray*)locations', '- (BOOL) textSelectionYellow',
    '- (void) setTextSelectionYellow:(BOOL)value', '- (NSRange) lineRange: (NSInteger)line', '- (void) toLine: (NSInteger) line\n{'])
syntax = '\n'.join(method(text[SYNTAX], s) for s in [
    '- (BOOL)braceHighlightFits:(NSRange)range inTextView:(NSTextView *)aTextView',
    '- (void)restoreBraceHighlightsIn:(NSTextView *)aTextView range:(NSRange)range'])
marked_text = method(text[SYNTAX], 'static BOOL TSTextStorageHasMarkedText(NSTextStorage *storage)')
experiment = '\n'.join(method(text[EXPERIMENT], s) for s in [
    '- (void)applyExperimentInvisibleCharacters', '- (void)highlightExperimentBracesAt:(NSArray *)locations',
    '- (void)highlightExperimentContent:(NSString *)rangeString'])
experiment_range = method(text[EXPERIMENT], 'static NSRange TSExperimentRange(NSTextView *view, NSRange range)')
scheme = re.sub(r'^#import "TSColorSupport.h"$', '', text[SCHEME], flags=re.M)
support = '\n'.join(method(text[SUPPORT], s) for s in [
    '- (NSArray *) colorArrayFromDictionary:', '- (NSColor *) colorFromDictionary:', '- (NSColor *) colorAndAlphaFromDictionary:',
    '- (NSColor *)liteColorWithKey:', '- (NSColor *)darkColorWithKey:',
    '- (NSColor *)liteColorAndAlphaWithKey:', '- (NSColor *)darkColorAndAlphaWithKey:',
    '- (NSColor *)opaqueColorForKey: (NSString *)theKey fromDictionary:', '- (NSColor *)colorForKey: (NSString *)theKey fromDictionary:',
    '- (NSColor *)insertionPointColorFromDictionary:', '- (NSColor *)selectionColorFromDictionary:'])

globals_m = text[GLOBALS_M]
keys = dict(re.findall(r'^NSString \*(\w+Key)\s*=\s*(@"[^"]*");', globals_m, re.M))
defines = '\n'.join(f'#define {k} {v}' for k, v in sorted(keys.items()))
marker_keys = '\n'.join(f'NSString *{k} = {keys[k]};' for k in [
    'showSpaceCharacterKey', 'showFullwidthSpaceCharacterKey', 'showTabCharacterKey', 'showNewLineCharacterKey',
    'SpaceCharacterKindKey', 'FullwidthSpaceCharacterKindKey', 'TabCharacterKindKey', 'NewLineCharacterKindKey'])

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSThemeAlpha.h"
#import "TSThemeSystemColor.h"
#import "TSPreviewSplitDivider.h"
#import "TSLayoutManager.h"
#import "TSReverseSyncMark.h"
#define SUD [NSUserDefaults standardUserDefaults]
@@DEFINES@@
#define MOJAVEORHIGHER
BOOL atLeastMojave = YES;
static NSString * const TSThemeNoteTextKey = @"NoteText", * const TSThemeNoteBackgroundKey = @"NoteBackground";
NSDictionary *liteColors, *darkColors;
NSString *SourceColorChangedNotification = @"SourceColorChangedNotification";

@interface TSColorSupport : NSObject
@end
@implementation TSColorSupport
+ (id)sharedInstance { static id shared; if (!shared) shared = [self new]; return shared; }
@@SUPPORT@@
@end
@@SCHEME@@

static int failures;
static NSString *Stage = @"";
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s: %s\n", Stage.UTF8String, what.UTF8String); } }

// The themes by title, as the Themes folder holds them.
static NSDictionary<NSString *, NSDictionary *> *Themes;
NSDictionary *TSWindowThemeColors(NSString *title) { return Themes[title]; }

// The Previews: only told to redraw their paper in the theme's color.
// A text view that counts how often it is asked to draw itself again.
@class TSDocument;
// As TSTextView: its document, and its -selectAll: (production).
@interface CountingTextView : NSTextView
@property NSInteger redrawRequests;
@property (weak) TSDocument *document;
@end
@implementation CountingTextView
- (void)setNeedsDisplay:(BOOL)flag
{
    if (flag) self.redrawRequests++;
    [super setNeedsDisplay:flag];
}
@end

@interface FakePDFView : NSView
@property NSInteger paperUpdates;
- (void)updatePreviewPaperColor;
@end
@implementation FakePDFView
- (void)updatePreviewPaperColor { self.paperUpdates++; }
@end

@interface TSDocument : NSObject {
    @public
    NSTextView *textView1, *textView2, *textView, *scrapTextView, *outputText;
    NSWindow *textWindow, *fullSplitWindow, *outputWindow;
    BOOL windowIsSplit, braceHighlighting, contentHighlighting, scrapBraceHighlighting, scrapContentHighlighting,
         textSelectionYellow, invisibleCharactersShowing, skipTextWindow;
    NSArray *highlightedBraceLocations, *scrapHighlightedBraceLocations;
    NSRange highlightedContentRange, scrapHighlightedContentRange;
    NSUInteger braceHighlightGeneration, scrapBraceHighlightGeneration, highlightedTextLength, highlightedGeneration,
               scrapHighlightedTextLength, scrapHighlightedGeneration;
}
@property (copy) NSString *name;
@property (strong) NSDictionary *EntryColorAttribute, *commandColorAttribute, *commentColorAttribute,
    *explColorAttribute1, *explColorAttribute2, *explColorAttribute3, *explColorAttribute4, *explColorAttribute5,
    *explColorAttribute6, *explColorAttribute7, *footnoteColorAttribute, *fullwidthSymbolColorAttribute,
    *indexColorAttribute, *markerColorAttribute, *markerColorCurlyAttribute, *markerColorParenAttribute,
    *markerColorSquareAttribute, *commentXMLColorAttribute, *tagXMLColorAttribute,
    *specialXMLColorAttribute, *parameterXMLColorAttribute, *valueXMLColorAttribute;
@property (strong) TSSyntaxColorScheme *syntaxColorScheme;
@property (strong) NSTextStorage *textStorage;
@property (strong) NSTextView *logTextView;
@property (strong) NSWindow *logWindow, *pdfKitWindow, *scrapWindow;
@property (strong) FakePDFView *myPDFKitView, *myPDFKitView2;
@property BOOL syntaxColor;
// As TSDocument declares them.
@property (strong) NSColor *sourceSelectionColor;
@property (strong) NSColor *sourceThemeBackgroundColor;
@property (strong) NSColor *reverseSyncColor, *reverseSyncTextColor;
@property (assign) BOOL reverseSyncNearBackground, reverseSyncNearActiveLine;
@property (assign) NSRange reverseSyncRange;
@property BOOL syntaxcolorEntry, blockCursor;
@property (strong) NSColor *invisibleCharacterColor;
@property (strong) NSColor *imageForegroundColor;
@property (strong) NSColor *imageBackgroundColor;
@property (strong) NSColor *previewDirectSyncColor;
@property (weak, readonly) NSTextView *reverseSyncTextView;
@property (strong) NSString *windowThemeTitle;
@property (strong) NSDictionary *windowThemeColors;
// What the stand-ins were asked.
@property NSInteger experimentUpdates, highlightsEnded;
- (void)colorizeVisibleAreaInTextView:(NSTextView *)view;
- (void)colorizeExperimentSource;
- (void)restoreBraceHighlightsIn:(NSTextView *)aTextView range:(NSRange)range;
- (BOOL)braceHighlightFits:(NSRange)range inTextView:(NSTextView *)aTextView;
- (void)changeColorsUsingDictionary:(NSDictionary *)colorDictionary;
- (void)applyInvisibleCharacterColor;
- (void)applyReverseSyncColorToTextView:(NSTextView *)aTextView;
- (void)applyPreviewColorsFromDictionary:(NSDictionary *)colorDictionary dark:(BOOL)withDarkColors;
- (void)previewDidChangeEffectiveAppearance;
- (BOOL)sourceIsDark;
- (NSDictionary *)themeColorsForDark:(BOOL)dark;
- (NSDictionary *)reloadWindowTheme;
- (void)setTextSelectionYellow:(BOOL)value;
- (BOOL)textSelectionYellow;
- (void)endReverseSyncSelection;
- (void)refreshReverseSyncMark;
- (void)reverseSyncSelectionDidChangeIn:(NSTextView *)aTextView;
- (void)settleReverseSyncRange;
- (void)reverseSyncToLine:(NSInteger)line;
- (NSRange)lineRange:(NSInteger)line;
- (void)toLine:(NSInteger)line;
@end
@implementation CountingTextView (SelectAll)
@@SELECT_ALL@@
@end
// The document whose theme was applied last and its color of the invisible characters; only mutations read them.
TSDocument *TSTestLastThemed;
NSColor *TSTestLastInvisibleColor;

@@MARKED_TEXT@@
@@EXPERIMENT_RANGE@@

@implementation TSDocument
- (NSTextView *)textView { return textView; }
// As -[TSDocument textViewDidChangeSelection:] passes the change on (the source is checked for the call).
- (void)textViewDidChangeSelection:(NSNotification *)notification { [self reverseSyncSelectionDidChangeIn:notification.object]; }
- (void)updateExperimentThemeColors { self.experimentUpdates++; }
- (void)followThemeWithPreviewAppearance {}
- (void)endWindowThemePreview {}
- (void)resetHighlight:(id)sender { self.highlightsEnded++; }
- (void)resetBackgroundColor:(id)sender { self.highlightsEnded++; }
- (void)resetExperimentHighlight:(id)sender { self.highlightsEnded++; }
- (void)resetExperimentBackgroundColor:(id)sender { self.highlightsEnded++; }
// The coloring of the real document removes the colors of the text it colors, and then gives the highlights of the
// braces again.
- (void)recolor:(NSTextView *)view
{
    if (view == nil)
        return;
    NSRange all = NSMakeRange(0, view.string.length);
    [view.layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:all];
    [view.layoutManager removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:all];
    [self restoreBraceHighlightsIn:view range:all];
}
- (void)colorizeVisibleAreaInTextView:(NSTextView *)view { [self recolor:view]; }
- (void)colorizeExperimentSource { [self recolor:scrapTextView]; }
@@CHANGE_COLORS@@
@@WINDOW_THEME@@
@@DOCUMENT@@
@@SYNTAX@@
@@EXPERIMENT@@
@end

// The colors the marks of invisible characters are drawn with.
static NSMutableArray<NSColor *> *MarkColors;
static void (*OriginalMarker)(id, SEL, NSString *, NSUInteger, NSPoint, NSDictionary *, NSMutableDictionary *);
static void RecordMarker(id layout, SEL cmd, NSString *marker, NSUInteger glyph, NSPoint origin, NSDictionary *attributes, NSMutableDictionary *cache)
{
    [MarkColors addObject:attributes[NSForegroundColorAttributeName] ?: NSColor.clearColor];
    OriginalMarker(layout, cmd, marker, glyph, origin, attributes, cache);
}

static NSBitmapImageRep *Bitmap(NSInteger width, NSInteger height)
{
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4
                                                     hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
                                                  bytesPerRow:width * 4 bitsPerPixel:32];
}
// A color as it comes out in such a bitmap.
static void PixelOf(NSColor *color, unsigned char pixel[4])
{
    NSBitmapImageRep *rep = Bitmap(1, 1);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [color setFill];
    NSRectFill(NSMakeRect(0, 0, 1, 1));
    [NSGraphicsContext restoreGraphicsState];
    memcpy(pixel, rep.bitmapData, 4);
}
static BOOL Near(const unsigned char *a, const unsigned char *b)
{
    return abs(a[0] - b[0]) <= 2 && abs(a[1] - b[1]) <= 2 && abs(a[2] - b[2]) <= 2;
}
// The view drawn into a bitmap: how many of its pixels have each of the colors.
static void DrawAndCount(NSTextView *view, NSArray<NSColor *> *colors, NSInteger *counts)
{
    NSInteger width = NSWidth(view.bounds), height = NSHeight(view.bounds);
    NSBitmapImageRep *rep = Bitmap(width, height);
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [view displayRectIgnoringOpacity:view.bounds inContext:context];
    [context flushGraphics];
    unsigned char wanted[8][4];
    for (NSUInteger c = 0; c < colors.count; c++) { PixelOf(colors[c], wanted[c]); counts[c] = 0; }
    const unsigned char *data = rep.bitmapData;
    for (NSInteger y = 0; y < height; y++)
        for (NSInteger x = 0; x < width; x++)
            for (NSUInteger c = 0; c < colors.count; c++)
                if (Near(data + y * rep.bytesPerRow + x * 4, wanted[c])) counts[c]++;
}

static NSColor *Background(NSTextView *view, NSUInteger at)
{
    return [view.layoutManager temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:at effectiveRange:NULL];
}
static NSColor *Foreground(NSTextView *view, NSUInteger at)
{
    return [view.layoutManager temporaryAttribute:NSForegroundColorAttributeName atCharacterIndex:at effectiveRange:NULL];
}
static BOOL Same(NSColor *a, NSColor *b) { return a != nil && b != nil && [a isEqual:b]; }
static NSString *Hex(NSColor *color)
{
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!c) return @"none";
    return [NSString stringWithFormat:@"#%02lX%02lX%02lX", lround(MAX(0, MIN(1, c.redComponent)) * 255),
            lround(MAX(0, MIN(1, c.greenComponent)) * 255), lround(MAX(0, MIN(1, c.blueComponent)) * 255)];
}
static double Luminance(NSColor *color)
{
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    double v[3] = {c.redComponent, c.greenComponent, c.blueComponent}, l[3];
    for (int i = 0; i < 3; i++) { double x = MAX(0, MIN(1, v[i])); l[i] = x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4); }
    return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2];
}
static double Contrast(NSColor *a, NSColor *b)
{
    double la = Luminance(a), lb = Luminance(b);
    return (MAX(la, lb) + 0.05) / (MIN(la, lb) + 0.05);
}

// The CIE76 difference of two colors.
static double Difference(NSColor *a, NSColor *b)
{
    double lab[2][3];
    NSColor *both[2] = {a, b};
    for (int k = 0; k < 2; k++) {
        NSColor *c = [both[k] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        double v[3] = {c.redComponent, c.greenComponent, c.blueComponent};
        for (int i = 0; i < 3; i++) v[i] = v[i] <= 0.04045 ? v[i] / 12.92 : pow((v[i] + 0.055) / 1.055, 2.4);
        double f[3] = {(0.4124 * v[0] + 0.3576 * v[1] + 0.1805 * v[2]) / 0.95047, 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2],
                       (0.0193 * v[0] + 0.1192 * v[1] + 0.9505 * v[2]) / 1.08883};
        for (int i = 0; i < 3; i++) f[i] = f[i] > 0.008856 ? cbrt(f[i]) : 7.787 * f[i] + 16.0 / 116;
        lab[k][0] = 116 * f[1] - 16; lab[k][1] = 500 * (f[0] - f[1]); lab[k][2] = 200 * (f[1] - f[2]);
    }
    return sqrt(pow(lab[0][0] - lab[1][0], 2) + pow(lab[0][1] - lab[1][1], 2) + pow(lab[0][2] - lab[1][2], 2));
}
static BOOL Underlined(NSTextView *view)
{
    return view.selectedTextAttributes[NSUnderlineStyleAttributeName] != nil || view.selectedTextAttributes[NSUnderlineColorAttributeName] != nil;
}
// A window drawn as the key window, never ordered in, so that a text view in it draws its selection as it is in use.
@interface KeyWindow : NSWindow
@end
@implementation KeyWindow
- (BOOL)isKeyWindow { return YES; }
- (BOOL)isMainWindow { return YES; }
@end
// The next turns of the run loop, which settle the selection a reverse sync made: until a block put on the main queue
// after the settling has run.
static void Settle(void)
{
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!done && limit.timeIntervalSinceNow > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
static NSBitmapImageRep *Drawn(NSView *view)
{
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}

static NSString *const Text = @"x{a　b}y　\n";
static NSTextView *MakeView(NSTextStorage *storage, NSRect frame, BOOL own)
{
    if (!own) {
        // The Experiment source starts with the layout manager of its nib.
        NSTextView *view = [[CountingTextView alloc] initWithFrame:frame];
        view.font = [NSFont userFixedPitchFontOfSize:40];
        view.string = Text;
        return view;
    }
    // As -[TSTextView awakeFromNib]: TSLayoutManager.
    TSLayoutManager *layout = [TSLayoutManager new];
    NSTextContainer *container = [[NSTextContainer alloc] initWithContainerSize:NSMakeSize(NSWidth(frame), FLT_MAX)];
    [layout addTextContainer:container];
    [storage addLayoutManager:layout];
    return [[CountingTextView alloc] initWithFrame:frame textContainer:container];
}
static TSDocument *MakeDocument(NSString *name, NSAppearance *appearance)
{
    TSDocument *doc = [TSDocument new];
    doc.name = name;
    doc.syntaxColor = YES;
    doc->invisibleCharactersShowing = YES;
    doc.textStorage = [[NSTextStorage alloc] initWithString:Text attributes:@{NSFontAttributeName: [NSFont userFixedPitchFontOfSize:40]}];
    doc->textView1 = MakeView(doc.textStorage, NSMakeRect(0, 0, 400, 120), YES);
    doc->textView2 = MakeView(doc.textStorage, NSMakeRect(0, 120, 400, 120), YES);
    doc->textView = doc->textView1;
    ((CountingTextView *)doc->textView1).document = doc;
    ((CountingTextView *)doc->textView2).document = doc;
    doc->scrapTextView = MakeView(nil, NSMakeRect(0, 0, 400, 120), NO);
    doc->textWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 240) styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:YES];
    doc->textWindow.releasedWhenClosed = NO;
    doc->textWindow.appearance = appearance;
    [doc->textWindow.contentView addSubview:doc->textView1];
    [doc->textWindow.contentView addSubview:doc->textView2];
    doc.scrapWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 120) styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:YES];
    doc.scrapWindow.releasedWhenClosed = NO;
    doc.scrapWindow.appearance = appearance;
    [doc.scrapWindow.contentView addSubview:doc->scrapTextView];
    doc.myPDFKitView = [FakePDFView new];
    doc.myPDFKitView2 = [FakePDFView new];
    for (TSLayoutManager *layout in @[doc->textView1.layoutManager, doc->textView2.layoutManager])
        [layout setInvisibleCharactersEnabled:YES];
    return doc;
}

// What a theme gives, read with the look-ups of TSColorSupport that the document uses.
typedef struct { __unsafe_unretained NSColor *text, *background, *content, *braces, *reverse, *invisible, *imageText, *imageBackground, *previewSync; } Expected;
static NSMutableArray *Kept;
static Expected ExpectedOf(NSDictionary *theme, BOOL dark)
{
    TSColorSupport *support = [TSColorSupport sharedInstance];
    // The colors of the Preview as the wells of Settings show them (-[TSPreferences editingColorForKey:]).
    NSColor *imageText = [support colorForKey:@"ImageForeground" fromDictionary:theme isWindowDark:dark];
    if (imageText != nil && imageText.alphaComponent == 0) imageText = [imageText colorWithAlphaComponent:1];
    NSArray *colors = @[[support opaqueColorForKey:@"EditorText" fromDictionary:theme isWindowDark:dark],
                        [support opaqueColorForKey:@"EditorBackground" fromDictionary:theme isWindowDark:dark],
                        [support colorFromDictionary:theme andKey:@"EditorHighlightContent"],
                        [support colorFromDictionary:theme andKey:@"EditorHighlightBraces"],
                        [support opaqueColorForKey:@"EditorReverseSync" fromDictionary:theme isWindowDark:dark],
                        [support opaqueColorForKey:@"EditorInvisibleChar" fromDictionary:theme isWindowDark:dark],
                        imageText, [support colorForKey:@"ImageBackground" fromDictionary:theme isWindowDark:dark],
                        [support colorForKey:@"PreviewDirectSync" fromDictionary:theme isWindowDark:dark]];
    [Kept addObject:colors];
    return (Expected){colors[0], colors[1], colors[2], colors[3], colors[4], colors[5], colors[6], colors[7], colors[8]};
}

// The highlights of the braces at 1 and 5 and of the text from one to the other, asked for anew and given again after
// coloring.
static void CheckHighlights(TSDocument *doc, Expected e, NSString *theme)
{
    NSString *who = [NSString stringWithFormat:@"document %@ (%@)", doc.name, theme];
    [SUD setBool:YES forKey:CheckBraceEnabledKey];
    [SUD setBool:YES forKey:HighlightContentEnabledKey];
    for (int split = 1; split >= 0; split--) {
        doc->windowIsSplit = split;
        NSArray<NSTextView *> *views = split ? @[doc->textView1, doc->textView2] : @[doc->textView];
        NSRange all = NSMakeRange(0, Text.length);
        for (NSTextView *view in @[doc->textView1, doc->textView2]) {
            [view.layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:all];
            [view.layoutManager removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:all];
        }
        doc->braceHighlighting = doc->contentHighlighting = NO;
        [doc highlightContent:NSStringFromRange(NSMakeRange(1, 5))];
        [doc highlightBracesAt:@[@1, @5]];
        Check(doc->braceHighlighting && doc->contentHighlighting, [who stringByAppendingString:@": the braces and the text between them are highlighted"]);
        for (NSTextView *view in views) {
            NSString *part = [NSString stringWithFormat:@"%@, %@", who, !split ? @"source not split" : view == doc->textView1 ? @"upper part" : @"lower part"];
            Check(Same(Background(view, 2), e.content) && Same(Background(view, 4), e.content),
                  [NSString stringWithFormat:@"%@: the text between the braces has the background of the document's theme (%@, drawn %@)", part, Hex(e.content), Hex(Background(view, 2))]);
            Check(Same(Foreground(view, 1), e.braces) && Same(Foreground(view, 5), e.braces),
                  [NSString stringWithFormat:@"%@: the braces have the color of the document's theme (%@, drawn %@)", part, Hex(e.braces), Hex(Foreground(view, 1))]);
            [doc colorizeVisibleAreaInTextView:view];
            Check(Same(Background(view, 2), e.content) && Same(Background(view, 4), e.content),
                  [NSString stringWithFormat:@"%@: colored again, the text between the braces keeps the background of the document's theme (drawn %@)", part, Hex(Background(view, 2))]);
            Check(Same(Foreground(view, 1), e.braces) && Same(Foreground(view, 5), e.braces),
                  [NSString stringWithFormat:@"%@: colored again, the braces keep the color of the document's theme (drawn %@)", part, Hex(Foreground(view, 1))]);
        }
    }
    doc->windowIsSplit = YES;
    NSTextView *scrap = doc->scrapTextView;
    NSRange all = NSMakeRange(0, scrap.string.length);
    [scrap.layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:all];
    [scrap.layoutManager removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:all];
    doc->scrapBraceHighlighting = doc->scrapContentHighlighting = NO;
    [doc highlightExperimentContent:NSStringFromRange(NSMakeRange(1, 5))];
    [doc highlightExperimentBracesAt:@[@1, @5]];
    Check(Same(Background(scrap, 2), e.content) && Same(Foreground(scrap, 1), e.braces) && Same(Foreground(scrap, 5), e.braces),
          [NSString stringWithFormat:@"%@, Experiment: the braces and the text between them have the colors of the document's theme (drawn %@ and %@)", who, Hex(Foreground(scrap, 1)), Hex(Background(scrap, 2))]);
    [doc colorizeExperimentSource];
    Check(Same(Background(scrap, 2), e.content) && Same(Foreground(scrap, 1), e.braces) && Same(Foreground(scrap, 5), e.braces),
          [NSString stringWithFormat:@"%@, Experiment: colored again, they keep the colors of the document's theme (drawn %@ and %@)", who, Hex(Foreground(scrap, 1)), Hex(Background(scrap, 2))]);
    Check(doc.highlightsEnded == 0, [who stringByAppendingString:@": no highlight was ended"]);
}

// The marks of the invisible characters: the color the layout managers have, the color they draw with, and the pixels.
// `others` are the colors of the same marks in the themes of the other documents.
static void CheckInvisibles(TSDocument *doc, Expected e, NSString *theme, NSArray<NSColor *> *others)
{
    NSString *who = [NSString stringWithFormat:@"document %@ (%@)", doc.name, theme];
    Check(Same(doc.invisibleCharacterColor, e.invisible), [who stringByAppendingString:@": the document keeps the color of the invisible characters of its theme"]);
    NSArray<NSTextView *> *views = @[doc->textView1, doc->textView2, doc->scrapTextView];
    NSArray<NSString *> *names = @[@"upper part", @"lower part", @"Experiment"];
    for (NSUInteger i = 0; i < views.count; i++) {
        NSTextView *view = views[i];
        NSString *part = [NSString stringWithFormat:@"%@, %@", who, names[i]];
        TSLayoutManager *layout = (TSLayoutManager *)view.layoutManager;
        Check([layout isKindOfClass:TSLayoutManager.class], [part stringByAppendingString:@": the layout manager draws invisible characters"]);
        if (![layout isKindOfClass:TSLayoutManager.class]) continue;
        Check(Same(layout.invisibleCharacterColor, e.invisible),
              [NSString stringWithFormat:@"%@: the layout manager has the color of the document's theme (%@, has %@)", part, Hex(e.invisible), Hex(layout.invisibleCharacterColor)]);
        [MarkColors removeAllObjects];
        NSMutableArray<NSColor *> *colors = [NSMutableArray arrayWithObject:e.invisible];
        for (NSColor *other in others)
            if (![Hex(other) isEqual:Hex(e.invisible)]) [colors addObject:other];
        NSInteger counts[8];
        DrawAndCount(view, colors, counts);
        BOOL own = MarkColors.count >= 2;
        for (NSColor *drawn in MarkColors) own = own && Same(drawn, e.invisible);
        Check(own, [NSString stringWithFormat:@"%@: the two fullwidth spaces are marked in the color of the document's theme (%@, drawn with %@)",
                    part, Hex(e.invisible), MarkColors.count ? Hex(MarkColors.firstObject) : @"nothing"]);
        Check(counts[0] >= 400, [NSString stringWithFormat:@"%@: the marks are drawn in the color of the document's theme (%ld pixels of %@)", part, (long)counts[0], Hex(e.invisible)]);
        // The edges of the letters may have a few pixels of any color between the text and its background.
        for (NSUInteger c = 1; c < colors.count; c++)
            Check(counts[c] * 4 < counts[0], [NSString stringWithFormat:@"%@: no mark is drawn in the color of another document's theme (%ld pixels of %@, %ld of its own %@)",
                                              part, (long)counts[c], Hex(colors[c]), (long)counts[0], Hex(e.invisible)]);
        if (getenv("TS_TRACE")) printf("%s: %ld pixels of the mark color, others %ld %ld\n", part.UTF8String, (long)counts[0], colors.count > 1 ? (long)counts[1] : 0, colors.count > 2 ? (long)counts[2] : 0);
    }
}

static void CheckPreviewColors(TSDocument *doc, Expected e, NSString *theme)
{
    NSString *who = [NSString stringWithFormat:@"document %@ (%@)", doc.name, theme];
    Check(Same(doc.imageForegroundColor, e.imageText) && doc.imageForegroundColor.alphaComponent > 0,
          [NSString stringWithFormat:@"%@: the text of copied images has the color of the document's theme, never transparent (%@, has %@)", who, e.imageText, doc.imageForegroundColor]);
    Check(Same(doc.imageBackgroundColor, e.imageBackground),
          [NSString stringWithFormat:@"%@: the background of copied images is that of the document's theme (%@, has %@)", who, e.imageBackground, doc.imageBackgroundColor]);
    Check(Same(doc.previewDirectSyncColor, e.previewSync),
          [NSString stringWithFormat:@"%@: the sync mark of the Preview has the color of the document's theme (%@, has %@)", who, e.previewSync, doc.previewDirectSyncColor]);
}

static NSColor *SelectionBackground(NSTextView *view) { return view.selectedTextAttributes[NSBackgroundColorAttributeName]; }

// The mark of the reverse sync, which the sync puts on the source in use of the document it shows.
static void CheckReverseSync(TSDocument *doc, Expected e, NSString *theme, BOOL markNow)
{
    NSString *who = [NSString stringWithFormat:@"document %@ (%@)", doc.name, theme];
    Check(Same(doc.reverseSyncColor, e.reverse), [who stringByAppendingString:@": the document keeps the color of the reverse sync of its theme"]);
    if (markNow) {
        [doc setTextSelectionYellow:YES];
        [doc applyReverseSyncColorToTextView:[doc textView]];
    }
    Check(doc.reverseSyncTextView == doc->textView && Same(SelectionBackground(doc->textView), e.reverse),
          [NSString stringWithFormat:@"%@: the reverse sync marks the selection in the color of the document's theme (%@, marked %@)", who, Hex(e.reverse), Hex(SelectionBackground(doc->textView))]);
    // The text on the mark is drawn in black or white, whichever reads there; when both do, the one farther from the text.
    BOOL bothRead = Contrast(NSColor.blackColor, e.reverse) >= 4.5 && Contrast(NSColor.whiteColor, e.reverse) >= 4.5;
    NSColor *against = bothRead ? e.text : e.reverse;
    NSColor *best = Contrast(NSColor.blackColor, against) >= Contrast(NSColor.whiteColor, against) ? NSColor.blackColor : NSColor.whiteColor;
    Check(Same(doc.reverseSyncTextColor, best) && Contrast(best, e.reverse) >= 4.5,
          [NSString stringWithFormat:@"%@: the text on the mark is black or white, whichever reads there (%@ on %@)", who, Hex(doc.reverseSyncTextColor), Hex(e.reverse)]);
    NSColor *onMark = doc->textView.selectedTextAttributes[NSForegroundColorAttributeName];
    Check(Same(onMark, doc.reverseSyncTextColor),
          [NSString stringWithFormat:@"%@: the mark draws its text in that color, not the text color of the system's selection (%@)", who,
           doc->textView.selectedTextAttributes[NSForegroundColorAttributeName]]);
    // A mark that hardly differs from the background, or from the highlight of the active line while that is drawn, is
    // underlined in the color of its text; no other is.
    NSColor *activeLine = doc.EntryColorAttribute[NSBackgroundColorAttributeName];
    BOOL nearBackground = Difference(e.reverse, e.background) < 20, nearLine = activeLine != nil && Difference(e.reverse, activeLine) < 20;
    BOOL underline = nearBackground || (nearLine && doc.syntaxcolorEntry && !doc.blockCursor);
    NSDictionary *selected = doc->textView.selectedTextAttributes;
    Check(doc.reverseSyncNearBackground == nearBackground && doc.reverseSyncNearActiveLine == nearLine && (underline ? [selected[NSUnderlineStyleAttributeName] integerValue] == NSUnderlineStyleThick
                                                                 && Same(selected[NSUnderlineColorAttributeName], doc.reverseSyncTextColor) : !Underlined(doc->textView)),
          [NSString stringWithFormat:@"%@: the mark is underlined in the color of its text only when it hardly differs from the background (difference %.1f, underline %@ in %@)",
           who, Difference(e.reverse, e.background), selected[NSUnderlineStyleAttributeName], Hex(selected[NSUnderlineColorAttributeName])]);
    NSTextView *other = doc->textView == doc->textView1 ? doc->textView2 : doc->textView1;
    Check(Same(SelectionBackground(other), doc.sourceSelectionColor) && !Underlined(other),
          [NSString stringWithFormat:@"%@: the other part keeps the selection color (%@)", who, Hex(SelectionBackground(other))]);
}

static void Everything(TSDocument *doc, NSString *theme, BOOL dark, NSArray<NSString *> *otherThemes, BOOL marked)
{
    Expected e = ExpectedOf(Themes[theme], dark);
    NSMutableArray<NSColor *> *others = [NSMutableArray array];
    for (NSString *other in otherThemes) [others addObject:ExpectedOf(Themes[other], dark).invisible];
    Check(Same(doc->textView1.textColor, e.text) && Same(doc->textView1.backgroundColor, e.background),
          [NSString stringWithFormat:@"document %@ (%@): the source has the text and background of its theme", doc.name, theme]);
    CheckHighlights(doc, e, theme);
    CheckInvisibles(doc, e, theme, others);
    CheckPreviewColors(doc, e, theme);
    CheckReverseSync(doc, e, theme, !marked);
}

// The colors of a theme were applied to the document.
static void Themed(TSDocument *doc)
{
    TSTestLastThemed = doc;
    TSTestLastInvisibleColor = doc.invisibleCharacterColor;
}
// Source › Theme, or (nil) Default Theme.
static void ChooseTheme(TSDocument *doc, NSString *title)
{
    [doc setWindowTheme:title];
    Themed(doc);
}
// A change of the themes of Settings, which every document hears.
static void SettingsChanged(NSArray<TSDocument *> *documents)
{
    for (TSDocument *doc in documents) {
        [doc changeColorsFromNotification:[NSNotification notificationWithName:SourceColorChangedNotification object:nil]];
        Themed(doc);
    }
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception)
{
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, const char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSSetUncaughtExceptionHandler(FailOnException);
    Themes = [NSDictionary dictionaryWithContentsOfFile:@(argv[1])];
    Kept = [NSMutableArray array];
    MarkColors = [NSMutableArray array];
    Method draw = class_getInstanceMethod(TSLayoutManager.class, @selector(drawInvisibleCharacter:atGlyphIndex:containerOrigin:attributes:cache:));
    OriginalMarker = (void *)method_getImplementation(draw);
    method_setImplementation(draw, (IMP)RecordMarker);
    // The fullwidth space is shown as a filled square, whose pixels have the color of the mark.
    [SUD setBool:YES forKey:showFullwidthSpaceCharacterKey];
    [SUD setInteger:1 forKey:FullwidthSpaceCharacterKindKey];

    for (int dark = 0; dark < 2; dark++) {
        NSAppearance *appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        NSString *mode = dark ? @"Dark Mode" : @"Light Mode";
        NSString *settings = dark ? @"DarkTheme" : @"LiteTheme";
        liteColors = Themes[@"LiteTheme"]; darkColors = Themes[@"DarkTheme"];
        TSDocument *a = MakeDocument(@"A", appearance), *b = MakeDocument(@"B", appearance), *c = MakeDocument(@"C", appearance);
        NSArray<TSDocument *> *documents = @[a, b, c];
        for (TSDocument *doc in documents) {
            // As when the windows of a document are made: the colors of Settings, then the Experiment source.
            [doc changeColors:dark];
            Themed(doc);
            [doc applyExperimentInvisibleCharacters];
        }

        // 1. All follow Settings.
        Stage = [mode stringByAppendingString:@", all documents with the theme of Settings"];
        for (TSDocument *doc in documents) Everything(doc, settings, dark, @[], NO);
        for (TSDocument *doc in documents) [doc endReverseSyncSelection];
        Check(Same(SelectionBackground(a->textView1), a.sourceSelectionColor) && !a->textSelectionYellow && a.reverseSyncTextView == nil,
              @"the next click or key gives the selection its color back");

        // 2. A gets a dark theme, then B a light one: A keeps its colors.
        Stage = [mode stringByAppendingString:@", A with DarkTheme, then B with LiteTheme"];
        ChooseTheme(a, @"DarkTheme");
        Everything(a, @"DarkTheme", dark, @[@"LiteTheme", settings], NO);
        ChooseTheme(b, @"LiteTheme");
        Everything(a, @"DarkTheme", dark, @[@"LiteTheme", settings], YES);
        Everything(b, @"LiteTheme", dark, @[@"DarkTheme", settings], NO);
        Everything(c, settings, dark, @[dark ? @"LiteTheme" : @"DarkTheme"], NO);
        {
            Expected ea = ExpectedOf(Themes[@"DarkTheme"], dark), eb = ExpectedOf(Themes[@"LiteTheme"], dark);
            printf("%s: text of A on the highlighted contents, contrast %.2f with A's own theme (%.2f with B's); on the reverse sync mark %.2f (%.2f with B's)\n",
                   mode.UTF8String, Contrast(ea.text, ea.content), Contrast(ea.text, eb.content), Contrast(ea.text, ea.reverse), Contrast(ea.text, eb.reverse));
        }

        // 3. B gets another theme while A and C are marked by the reverse sync; then A another one while marked.
        Stage = [mode stringByAppendingString:@", B with SolarizedLite while A is marked"];
        ChooseTheme(b, @"SolarizedLite");
        Everything(a, @"DarkTheme", dark, @[@"SolarizedLite", settings], YES);
        Everything(c, settings, dark, @[@"SolarizedLite", dark ? @"LiteTheme" : @"DarkTheme"], YES);
        Everything(b, @"SolarizedLite", dark, @[@"DarkTheme", settings], NO);
        Stage = [mode stringByAppendingString:@", A with a made-up theme while it is marked"];
        ChooseTheme(a, @"Ink");
        Check(a->textSelectionYellow, @"A is still marked by the reverse sync");
        Everything(a, @"Ink", dark, @[@"SolarizedLite", settings, @"DarkTheme"], YES);
        Everything(b, @"SolarizedLite", dark, @[@"Ink", settings], YES);
        Everything(c, settings, dark, @[@"SolarizedLite", @"Ink"], YES);
        [a endReverseSyncSelection];
        Check(Same(SelectionBackground(a->textView1), a.sourceSelectionColor) && Same(a.sourceSelectionColor, [[TSColorSupport sharedInstance] selectionColorFromDictionary:Themes[@"Ink"] isWindowDark:dark]),
              @"the next click or key gives A the selection color of its theme");

        // 4. The lower part of the split source in use.
        Stage = [mode stringByAppendingString:@", the lower part of A in use, B with Manteuffel"];
        a->textView = a->textView2;
        ChooseTheme(b, @"Manteuffel");
        Everything(a, @"Ink", dark, @[@"Manteuffel", settings], NO);
        Everything(b, @"Manteuffel", dark, @[@"Ink", settings], YES);
        [a endReverseSyncSelection];
        a->textView = a->textView1;

        // 5. The themes of Settings change: every document hears it, in either order. A and B keep their own.
        for (int order = 0; order < 2; order++) {
            Stage = [NSString stringWithFormat:@"%@, the themes of Settings changed (%@)", mode, order ? @"C, B, A hear it" : @"A, B, C hear it"];
            liteColors = Themes[order ? @"GLG-Lite" : @"SolarizedLite"]; darkColors = Themes[order ? @"PreTeXt-Dark" : @"SolarizedDark"];
            NSString *changed = dark ? (order ? @"PreTeXt-Dark" : @"SolarizedDark") : (order ? @"GLG-Lite" : @"SolarizedLite");
            SettingsChanged(order ? @[c, b, a] : documents);
            Everything(c, changed, dark, @[@"Ink", @"Manteuffel"], YES);
            Everything(a, @"Ink", dark, @[changed, @"Manteuffel"], NO);
            Everything(b, @"Manteuffel", dark, @[changed, @"Ink"], YES);
            [a endReverseSyncSelection];
        }
        NSString *changed = dark ? @"PreTeXt-Dark" : @"GLG-Lite";

        // 6. Default Theme: B follows Settings again; A keeps its own.
        Stage = [mode stringByAppendingString:@", B with Default Theme"];
        ChooseTheme(b, nil);
        Everything(b, changed, dark, @[@"Ink"], YES);
        Everything(a, @"Ink", dark, @[changed], NO);
        Everything(c, changed, dark, @[@"Ink"], YES);

        // 7. An Experiment source that gets its layout manager only now.
        Stage = [mode stringByAppendingString:@", an Experiment source made later"];
        [a->scrapTextView removeFromSuperview];
        a->scrapTextView = MakeView(nil, NSMakeRect(0, 0, 400, 120), NO);
        [a.scrapWindow.contentView addSubview:a->scrapTextView];
        ChooseTheme(b, @"LiteTheme");
        [a applyExperimentInvisibleCharacters];
        Everything(a, @"Ink", dark, @[@"LiteTheme", changed], YES);

        // 8. A color handed over anew is drawn: the views are asked to redraw, and only then.
        Stage = [mode stringByAppendingString:@", redrawing"];
        NSArray<CountingTextView *> *parts = @[(CountingTextView *)a->textView1, (CountingTextView *)a->textView2, (CountingTextView *)a->scrapTextView];
        for (CountingTextView *view in parts) view.redrawRequests = 0;
        a.invisibleCharacterColor = NSColor.systemPinkColor;
        [a applyInvisibleCharacterColor];
        Check(parts[0].redrawRequests == 1 && parts[1].redrawRequests == 1 && parts[2].redrawRequests == 1,
              @"the source and the Experiment source are drawn again with the new color of the invisible characters");
        [a applyInvisibleCharacterColor];
        Check(parts[0].redrawRequests == 1 && parts[1].redrawRequests == 1 && parts[2].redrawRequests == 1,
              @"the same color again draws nothing again");
        ChooseTheme(a, @"DarkTheme");
        Everything(a, @"DarkTheme", dark, @[@"LiteTheme", @"Ink"], YES);
        Check(a.myPDFKitView.paperUpdates > 0 && a.experimentUpdates > 0, @"the Preview and Experiment follow the theme of the document");

        // 9. A theme without the colors of the Preview: those Settings shows for it, with their opacity (the built-in
        // colors of TSColorSupport: a half transparent sync mark, a transparent background of copied images, black text).
        Stage = [mode stringByAppendingString:@", a theme without the colors of the Preview"];
        ChooseTheme(a, @"Bare");
        Everything(a, @"Bare", dark, @[@"LiteTheme"], YES);
        NSColor *sync = [a.previewDirectSyncColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        NSColor *ground = [a.imageBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        NSColor *ink = [a.imageForegroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        Check(sync != nil && fabs(sync.alphaComponent - 0.6) < 0.001 && fabs(sync.redComponent - (dark ? 0.882 : 1)) < 0.001,
              [NSString stringWithFormat:@"the sync mark of the Preview is the half transparent built-in color (%@)", sync]);
        Check(ground != nil && ground.alphaComponent == 0, [NSString stringWithFormat:@"copied images have a transparent background (%@)", ground]);
        Check(ink != nil && ink.alphaComponent == 1 && ink.redComponent == 0 && ink.greenComponent == 0 && ink.blueComponent == 0,
              [NSString stringWithFormat:@"copied images have black text (%@)", ink]);

        // 10. A PDF opened by itself: no source follows the appearance, so its Preview tells the document, which takes
        // the colors of the theme of Settings for the appearance now. A document with its source leaves that to the source.
        Stage = [mode stringByAppendingString:@", a PDF opened by itself"];
        liteColors = Themes[@"LiteTheme"]; darkColors = Themes[@"Ink"];
        NSAppearance *otherAppearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
        NSString *before = dark ? @"Ink" : @"LiteTheme", *after = dark ? @"LiteTheme" : @"Ink";
        TSDocument *pdf = MakeDocument(@"P", appearance);
        pdf->skipTextWindow = YES;
        [pdf changeColors:dark];
        CheckPreviewColors(pdf, ExpectedOf(Themes[before], dark), before);
        // The application changes; the hidden source window still has the appearance before.
        NSApp.appearance = otherAppearance;
        [pdf previewDidChangeEffectiveAppearance];
        CheckPreviewColors(pdf, ExpectedOf(Themes[after], !dark), after);
        [c setWindowTheme:nil];
        CheckPreviewColors(c, ExpectedOf(Themes[before], dark), before);
        [c previewDidChangeEffectiveAppearance];
        CheckPreviewColors(c, ExpectedOf(Themes[before], dark), before);
        NSApp.appearance = nil;

        // 11. Themes whose own colors would not read on the mark: without a mark of their own (the built-in one of the
        // mode, which the wells of Settings show too), with white, black and in-between text (SolarizedDark); with the
        // mark of the color of the background under green text, and a gray one under black text, on which black and white
        // both read, and two more such (white text with black commands, black text); with the mark of the color of
        // commands. The text on the mark is black or white whichever reads there, the one farther from the text when both
        // do (CheckReverseSync), so it differs from the text around it. A mark of the color of the background is underlined
        // too: drawn, the part marked shows even when its text already has the color of the mark's text.
        Stage = [mode stringByAppendingString:@", themes whose colors would not read on the mark"];
        TSColorSupport *support = [TSColorSupport sharedInstance];
        for (NSString *title in @[@"DarkNoMark", @"LiteNoMark", @"MidNoMark", @"GroundMark", @"GrayMark", @"CommandMark", @"WhiteOnGray", @"BlackOnGray", @"ActiveLineMark"]) {
            TSDocument *doc = [title isEqual:@"LiteNoMark"] || [title isEqual:@"CommandMark"] || [title hasSuffix:@"Gray"] || [title isEqual:@"GrayMark"] || [title isEqual:@"ActiveLineMark"] ? b : a;
            // The active line is highlighted (the mark is on it) where it has the color of the mark.
            BOOL onLine = [title isEqual:@"ActiveLineMark"];
            doc.syntaxcolorEntry = onLine;
            ChooseTheme(doc, title);
            NSColor *builtIn = dark ? [support darkColorWithKey:@"EditorReverseSync"] : [support liteColorWithKey:@"EditorReverseSync"];
            if ([title hasSuffix:@"NoMark"])
                Check(Same(doc.reverseSyncColor, builtIn) && Same([support colorForKey:@"EditorReverseSync" fromDictionary:Themes[title] isWindowDark:dark], doc.reverseSyncColor),
                      [NSString stringWithFormat:@"%@: the built-in mark of the mode, which Settings shows (%@)", title, Hex(doc.reverseSyncColor)]);
            CheckReverseSync(doc, ExpectedOf(Themes[title], dark), title, YES);
            NSColor *text = [support opaqueColorForKey:@"EditorText" fromDictionary:Themes[title] isWindowDark:dark];
            NSColor *command = [support colorFromDictionary:Themes[title] andKey:@"SyntaxCommand"];
            Check(!Same(doc.reverseSyncTextColor, doc.reverseSyncColor) && (!([title isEqual:@"GroundMark"] || [title isEqual:@"GrayMark"]) || !Same(doc.reverseSyncTextColor, text))
                  && (![title isEqual:@"CommandMark"] || !Same(doc.reverseSyncTextColor, command)),
                  [NSString stringWithFormat:@"%@: the text on the mark (%@) stands out from the text around it (%@)", title, Hex(doc.reverseSyncTextColor), Hex(text)]);
            BOOL ground = Difference(doc.reverseSyncColor, ExpectedOf(Themes[title], dark).background) < 20;
            Check(ground == ([title isEqual:@"GroundMark"] || [title isEqual:@"GrayMark"] || [title hasSuffix:@"OnGray"]),
                  [NSString stringWithFormat:@"%@: the mark %@ the color of the background", title, ground ? @"has" : @"does not have"]);
            Check(doc.reverseSyncNearActiveLine == onLine,
                  [NSString stringWithFormat:@"%@: the mark %@ the color of the highlight of the active line", title, onLine ? @"has" : @"does not have"]);
            if (ground || onLine) {
                // Drawn: a part of a line marked shows even when its text has the color the mark gives it already (a
                // command, say); nothing else changes.
                KeyWindow *window = [[KeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 180) styleMask:NSWindowStyleMaskBorderless
                                                                  backing:NSBackingStoreBuffered defer:YES];
                window.releasedWhenClosed = NO;
                window.appearance = appearance;
                NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 180)];
                window.contentView = view;
                view.font = [NSFont userFixedPitchFontOfSize:40];
                view.string = @"HH ab\nHH ab\nHH ab";
                view.textColor = text;
                view.backgroundColor = ExpectedOf(Themes[title], dark).background;
                view.drawsBackground = YES;
                NSRange target = NSMakeRange(6, 2);
                if (onLine)
                    [view.layoutManager addTemporaryAttributes:doc.EntryColorAttribute forCharacterRange:NSMakeRange(6, 5)];
                [view.layoutManager addTemporaryAttribute:NSForegroundColorAttributeName value:doc.reverseSyncTextColor forCharacterRange:target];
                [window makeFirstResponder:view];
                [doc applyReverseSyncColorToTextView:view];
                NSBitmapImageRep *before = Drawn(view);
                view.selectedRange = target;
                NSBitmapImageRep *after = Drawn(view);
                NSRect line = [view.layoutManager lineFragmentRectForGlyphAtIndex:target.location effectiveRange:NULL];
                CGFloat scale = before.pixelsWide / NSWidth(view.bounds);
                NSInteger inside = 0, outside = 0;
                for (NSInteger y = 0; y < before.pixelsHigh; y++)
                    for (NSInteger x = 0; x < before.pixelsWide; x++) {
                        NSUInteger p[5] = {0}, q[5] = {0};
                        [before getPixel:p atX:x y:y];
                        [after getPixel:q atX:x y:y];
                        if (p[0] == q[0] && p[1] == q[1] && p[2] == q[2]) continue;
                        if (y >= NSMinY(line) * scale && y < NSMaxY(line) * scale) inside++; else outside++;
                    }
                Check(inside >= 40 * scale && outside == 0,
                      [NSString stringWithFormat:@"%@: the part marked shows, its text already in the color of the mark's text (%ld pixels changed in its line, %ld elsewhere)",
                       title, (long)inside, (long)outside]);
                [window close];
                // The underline ends with the mark, and leaves a part of a split marked before.
                [doc endReverseSyncSelection];
                Check(!Underlined(doc->textView), [title stringByAppendingString:@": the selection is not underlined once the mark ends"]);
                NSTextView *first = doc->textView, *second = first == doc->textView1 ? doc->textView2 : doc->textView1;
                [doc setTextSelectionYellow:YES];
                [doc applyReverseSyncColorToTextView:first];
                doc->textView = second;
                [doc setTextSelectionYellow:YES];
                [doc applyReverseSyncColorToTextView:second];
                Check(!Underlined(first) && Underlined(second), [title stringByAppendingString:@": marking another part of the split takes the underline off the part marked before"]);
                doc->textView = first;
                [doc endReverseSyncSelection];
                [doc setTextSelectionYellow:YES];
                [doc applyReverseSyncColorToTextView:first];
                if (onLine) {
                    // Turning the highlight of the active line off, or the block cursor on, takes the underline off the
                    // mark showing; turning them back puts it on again.
                    doc.syntaxcolorEntry = NO;
                    [doc refreshReverseSyncMark];
                    BOOL off = !Underlined(first) && Same(SelectionBackground(first), doc.reverseSyncColor);
                    doc.syntaxcolorEntry = YES;
                    [doc refreshReverseSyncMark];
                    BOOL on = Underlined(first);
                    doc.blockCursor = YES;
                    [doc refreshReverseSyncMark];
                    BOOL block = !Underlined(first) && Same(SelectionBackground(first), doc.reverseSyncColor);
                    doc.blockCursor = NO;
                    [doc refreshReverseSyncMark];
                    Check(off && on && block && Underlined(first) && [doc textSelectionYellow],
                          [NSString stringWithFormat:@"%@: the mark showing loses its underline when the highlight of the active line is turned off (%d) or the block cursor on (%d), and gets it back (%d)",
                           title, off, block, on]);
                }
            }
            ChooseTheme(doc, doc == b ? @"LiteTheme" : @"DarkTheme");
            Check(!Underlined(doc->textView1) && !Underlined(doc->textView2),
                  [title stringByAppendingString:@": a mark kept into a theme whose mark differs from its background is not underlined"]);
            doc.syntaxcolorEntry = NO;
        }

        // 12. The selection a sync ends with keeps the mark, also after it selected something else on the way; so does a
        // change of the selection of the other part, and a second sync's selection. Any other change of the selection of
        // the part marked ends it, underline included: all the matches of a search, the first the sync's, and Select All
        // from the menu, which no click or key in the source ends the mark for (the view ends it, also when the mark is
        // on all the text already). A sync to a line the source no longer has
        // marks nothing and leaves the selection as it was. The document hears of the changes as the delegate of the views.
        Stage = [mode stringByAppendingString:@", a change of the selection after the mark"];
        {
            TSDocument *doc = b;
            ChooseTheme(doc, @"GrayMark");
            NSTextView *marked = doc->textView, *other = marked == doc->textView1 ? doc->textView2 : doc->textView1;
            id<NSTextViewDelegate> markedDelegate = marked.delegate, otherDelegate = other.delegate;
            marked.delegate = (id<NSTextViewDelegate>)doc;
            other.delegate = (id<NSTextViewDelegate>)doc;
            [doc endReverseSyncSelection];
            marked.selectedRange = NSMakeRange(0, 1);
            BOOL (^markedOn)(NSRange) = ^BOOL(NSRange range) {
                return [doc textSelectionYellow] && Underlined(marked) && Same(SelectionBackground(marked), doc.reverseSyncColor)
                    && NSEqualRanges(marked.selectedRange, range) && NSEqualRanges(doc.reverseSyncRange, range);
            };
            BOOL (^ended)(void) = ^BOOL(void) {
                return ![doc textSelectionYellow] && !Underlined(marked) && Same(SelectionBackground(marked), doc.sourceSelectionColor);
            };
            [doc setTextSelectionYellow:YES];
            [doc applyReverseSyncColorToTextView:marked];
            marked.selectedRange = NSMakeRange(1, 5);
            marked.selectedRange = NSMakeRange(2, 3);
            Settle();
            Check(markedOn(NSMakeRange(2, 3)), @"the selection the sync ends with keeps the mark, also after it selected something else");
            other.selectedRange = NSMakeRange(0, 2);
            Check(markedOn(NSMakeRange(2, 3)), @"a change of the selection of the other part keeps the mark");
            [doc setTextSelectionYellow:YES];
            [doc applyReverseSyncColorToTextView:marked];
            marked.selectedRange = NSMakeRange(4, 2);
            Settle();
            Check(markedOn(NSMakeRange(4, 2)), @"a second sync keeps the mark on its own selection");
            marked.selectedRanges = @[[NSValue valueWithRange:NSMakeRange(4, 2)], [NSValue valueWithRange:NSMakeRange(7, 1)]];
            Check(ended() && marked.selectedRanges.count == 2,
                  [NSString stringWithFormat:@"all the matches of a search, the first the sync's, end the mark and its underline (%lu ranges, underlined %d)",
                   (unsigned long)marked.selectedRanges.count, Underlined(marked)]);
            [doc setTextSelectionYellow:YES];
            [doc applyReverseSyncColorToTextView:marked];
            marked.selectedRange = NSMakeRange(4, 2);
            Settle();
            [marked selectAll:nil];
            Check(ended(), [NSString stringWithFormat:@"Select All after the sync ends the mark and its underline (selection %@, underlined %d)",
                            Hex(SelectionBackground(marked)), Underlined(marked)]);
            // A sync to all the text (a source of one line): Select All, which changes no selection, ends the mark too.
            [doc setTextSelectionYellow:YES];
            [doc applyReverseSyncColorToTextView:marked];
            marked.selectedRange = NSMakeRange(0, marked.string.length);
            Settle();
            Check(markedOn(NSMakeRange(0, marked.string.length)), @"a sync to all the text marks it");
            [marked selectAll:nil];
            Check(ended() && NSEqualRanges(marked.selectedRange, NSMakeRange(0, marked.string.length)),
                  [NSString stringWithFormat:@"Select All with the mark on all the text ends the mark and its underline (underlined %d)", Underlined(marked)]);
            marked.selectedRange = NSMakeRange(5, 3);
            [doc setTextSelectionYellow:YES];
            [doc applyReverseSyncColorToTextView:marked];
            [doc reverseSyncToLine:9];
            Settle();
            Check(ended() && NSEqualRanges(marked.selectedRange, NSMakeRange(5, 3)),
                  @"a sync to a line the source no longer has marks nothing and leaves the selection as it was");
            [marked selectAll:nil];
            Check(ended(), @"Select All after it draws no mark");
            [doc setTextSelectionYellow:YES];
            [doc applyReverseSyncColorToTextView:marked];
            [doc reverseSyncToLine:1];
            Settle();
            Check(markedOn([doc lineRange:1]), @"a sync to a line the source has selects the line and marks it");
            [doc endReverseSyncSelection];
            marked.delegate = markedDelegate;
            other.delegate = otherDelegate;
            ChooseTheme(doc, @"LiteTheme");
        }
        [pdf->textWindow close]; [pdf.scrapWindow close];
        for (TSDocument *doc in documents) { [doc->textWindow close]; [doc.scrapWindow close]; }
    }
    if (failures) return 1;
    printf("PASS: documents with different themes keep their own brace and contents highlights, reverse sync mark, "
           "invisible character marks and Preview colors\n");
    return 0;
} }
'''
program = PROGRAM
for name, value in {'SELECT_ALL': method(text[TEXTVIEW], '- (void)selectAll:(id)sender'), 'DEFINES': defines, 'SUPPORT': support, 'SCHEME': scheme, 'MARKED_TEXT': marked_text,
                    'EXPERIMENT_RANGE': experiment_range, 'CHANGE_COLORS': change_colors, 'WINDOW_THEME': window_theme,
                    'DOCUMENT': document, 'SYNTAX': syntax, 'EXPERIMENT': experiment}.items():
    program = program.replace(f'@@{name}@@', value)

# The themes that came with TeXShop before documents could have themes of their own.
NAMES = ('LiteTheme', 'DarkTheme', 'SolarizedLite', 'SolarizedDark', 'Dracula', 'Manteuffel', 'GLG-Lite', 'PreTeXt-Dark')
themes = {name: plistlib.loads((ROOT / 'Resources/TeXShop/Themes' / f'{name}.plist').read_bytes()) for name in NAMES}
# All of them give copied images the same colors, so one more is made up: Dracula with other colors for copied images
# (the text fully transparent, which is drawn opaque), for the invisible characters and for the sync mark of the Preview.
themes['Ink'] = dict(themes['Dracula'], ImageForeground=[0.1, 0.2, 0.6, 0], ImageBackground=[0.9, 0.95, 0.8, 1],
                     EditorInvisibleChar=[0.2, 0.7, 0.9, 1], PreviewDirectSync=[0.1, 0.9, 0.4, 0.5])
# A theme that Settings and the launch check accept without the colors of the Preview.
themes['Bare'] = {key: value for key, value in themes['Dracula'].items() if key not in ('ImageForeground', 'ImageBackground', 'PreviewDirectSync')}
# Themes that Settings and the launch check accept without the mark of the reverse sync: white text and black text.
themes['DarkNoMark'] = {key: value for key, value in themes['DarkTheme'].items() if key != 'EditorReverseSync'}
themes['LiteNoMark'] = {key: value for key, value in themes['LiteTheme'].items() if key != 'EditorReverseSync'}
# Text in between, which reads on neither built-in mark (contrast 2.95 and 2.83).
themes['MidNoMark'] = {key: value for key, value in themes['SolarizedDark'].items() if key != 'EditorReverseSync'}
# A mark of the color of the background (the built-in dark red) under green text, and one of the color of commands.
themes['GroundMark'] = dict(themes['DarkTheme'], EditorBackground=[0.581, 0.067, 0, 1], EditorReverseSync=[0.581, 0.067, 0, 1], EditorText=[0, 1, 0, 1])
themes['GrayMark'] = dict(themes['LiteTheme'], EditorBackground=[0.463, 0.463, 0.463, 1], EditorReverseSync=[0.463, 0.463, 0.463, 1])
# Marks of the color of the background on which black and white both read: under white text with black commands, and
# under black text on which white reads hardly (contrast 4.48).
themes['WhiteOnGray'] = dict(themes['LiteTheme'], EditorBackground=[0.459, 0.459, 0.459, 1], EditorReverseSync=[0.459, 0.459, 0.459, 1],
                             EditorText=[1, 1, 1, 1], SyntaxCommand=[0, 0, 0, 1])
themes['BlackOnGray'] = dict(themes['LiteTheme'], EditorBackground=[0.467, 0.467, 0.467, 1], EditorReverseSync=[0.467, 0.467, 0.467, 1])
# The highlight of the active line of the color of the mark, on a white background.
themes['ActiveLineMark'] = dict(themes['LiteTheme'], EditorBackground=[1, 1, 1, 1], EditorText=[0, 0, 0, 1], EntryColor=[0.467, 0.467, 0.467, 1],
                                EditorReverseSync=[0.467, 0.467, 0.467, 1])
themes['CommandMark'] = dict(themes['LiteTheme'], EditorReverseSync=[0, 0, 1, 1], SyntaxCommand=[0, 0, 1, 1])
# The pairs of themes that follow each other in a document or stand side by side must differ in what is checked.
for first, second, keys_checked in (('DarkTheme', 'LiteTheme', ('EditorHighlightContent', 'EditorHighlightBraces', 'EditorReverseSync', 'EditorInvisibleChar', 'PreviewDirectSync')),
                                    ('Ink', 'SolarizedLite', ('EditorHighlightContent', 'EditorHighlightBraces', 'EditorReverseSync', 'EditorInvisibleChar', 'ImageForeground', 'ImageBackground')),
                                    ('DarkTheme', 'Ink', ('EditorHighlightContent', 'EditorReverseSync', 'EditorInvisibleChar')),
                                    ('LiteTheme', 'Ink', ('ImageForeground', 'ImageBackground', 'PreviewDirectSync'))):
    for key in keys_checked:
        if themes[first].get(key) == themes[second].get(key):
            broken(f'{first} and {second} have the same {key}: the test needs themes that differ')

with tempfile.TemporaryDirectory(prefix='texshop-document-theme-colors-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='utf-8')
    (tmp / 'keys.m').write_text('#import <Cocoa/Cocoa.h>\n' + marker_keys + '\nBOOL atLeastMonterey = YES, atLeastSonoma = YES;\n', encoding='utf-8')
    (tmp / 'TSLayoutManager.m').write_text(text[LAYOUT], encoding='utf-8')
    # The mark's text color and underline, as mutated: found next to the probe before the one in Sources.
    (tmp / 'TSReverseSyncMark.h').write_text(text[MARK], encoding='utf-8')
    (tmp / 'themes.plist').write_bytes(plistlib.dumps(themes))
    sources = [tmp / 'probe.m', tmp / 'keys.m', tmp / 'TSLayoutManager.m', source_file(ROOT, 'TSAdvancedFindHighlights.m')]
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', *include_args(ROOT),
                            '-I', str(ROOT / 'Tests'), *map(str, sources), '-o', str(tmp / 'probe')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-3000:])
    result = subprocess.run([str(tmp / 'probe'), str(tmp / 'themes.plist')], capture_output=True, text=True, timeout=300)

for line in failures:
    print('FAIL: ' + line)
print(result.stdout, end='')
print(result.stderr, end='', file=sys.stderr)
if args.mutation:
    if not failures and not require_failed_check(args.mutation, result):
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    first = failures[0] if failures else next(line for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
    print(f'PASS: detected mutation {args.mutation}: {first.strip()}')
    sys.exit(0)
if failures or result.returncode:
    sys.exit(1)
