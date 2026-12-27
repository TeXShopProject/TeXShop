#!/usr/bin/env python3
"""The Advanced Find panel (Tests/AdvancedFindPanel.m): the controller on real text views, the routing of the
Find menu, the highlights drawn by the real TSLayoutManager (in pixels), and the panel in all 12 languages.
Nothing is displayed; the defaults stay in memory and the pasteboards are unique.

--image DIR writes the panel, its options and the highlights, light and dark, in English and Japanese
(--image-all-languages: in all 12).
--mutations breaks one rule at a time in a copy of the sources and checks that the test notices (--mutation NAME: only
that one; --jobs N at the same time)."""
from pathlib import Path
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from source_tree import include_args, source_file, advanced_find_syntax_sources

root = Path(__file__).resolve().parents[1]
LANGUAGES = ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN']

MUTATIONS = {
    'an option of the other kind of search drops the match': ('TSRegexFindOptions.h', '    return options & (both | ((options & TSRegexFindRegularExpression) ? regex : text));', '    return options & (both | regex | text);'),
    'the way the replacement string is read drops the match': ('TSAdvancedFindSettings.m', '    if (TSRegexFindMatchingOptions(options) != TSRegexFindMatchingOptions(self.options))\n        self.conditionVersion++;\n    [self.defaults setInteger:(NSInteger)options', '    if (options != self.options)\n        self.conditionVersion++;\n    [self.defaults setInteger:(NSInteger)options'),
    'a selection made since the search keeps its match': ('TSAdvancedFindController.m', '    if (self.selectedMatch.textView == textView)\n        self.selectedMatch = nil;\n', ''),
    'a selection made since Replace keeps the text put in': ('TSAdvancedFindController.m', '    if (self.replacedText.textView == textView)\n        self.replacedText = nil;\n', ''),
    'a find string changed and back keeps the match': ('TSAdvancedFindSettings.m', '    if (![findString isEqualToString:_findString])\n        self.conditionVersion++;\n', ''),
    'options set again unchanged drop the match': ('TSAdvancedFindSettings.m', '    if (TSRegexFindMatchingOptions(options) != TSRegexFindMatchingOptions(self.options))\n        self.conditionVersion++;\n    [self.defaults setInteger:(NSInteger)options', '    self.conditionVersion++;\n    [self.defaults setInteger:(NSInteger)options'),
    'Find Next keeps no groups': ('TSAdvancedFindController.m', '    for (NSUInteger k = 0; k < groupCount; k++)\n        [result addObject:[NSValue valueWithRange:group[k]]];', '    for (NSUInteger k = 0; k < groupCount; k++)\n        [result addObject:[NSValue valueWithRange:NSMakeRange(NSNotFound, 0)]];'),
    'the search after Replace passes a match at the end of the text put in': ('TSAdvancedFindController.m', '    if (replaced)\n        includingSelection = YES;\n', ''),
    'Replace ignores the match the search selected': ('TSAdvancedFindController.m', '    TSSelectedMatch *_Nullable selected = [self selectedMatchForFind:find inTextView:textView];\n    TSRegexFindReplacement', '    TSSelectedMatch *_Nullable selected = nil;\n    TSRegexFindReplacement'),
    'Replace & Find replaces its own text again': ('TSAdvancedFindController.m', 'TSReplacedText *_Nullable done = [self replacedTextInTextView:textView];', 'TSReplacedText *_Nullable done = nil;'),
    'the search after Replace goes on from the selection AppKit shows': ('TSAdvancedFindController.m', 'NSRange from = replaced ? NSMakeRange(NSMaxRange(replaced.inserted), 0) :', 'NSRange from = replaced ? NSMakeRange(NSMaxRange(textView.selectedRange), 0) :'),
    'Replace & Find stops at the empty match it replaced': ('TSAdvancedFindController.m', 'if (skipped != NSNotFound && NSEqualRanges(found, NSMakeRange(skipped, 0))) {', 'if (NO) {'),
    'the panel floats above the document windows': ('TSAdvancedFindPanelController.m',
        'unless -updateWindowLevel says that it floats.\n    [self updateWindowLevel];\n', 'unless -updateWindowLevel says that it floats.\n'),
    'Tab leaves the replacement field for the next control': ('TSAdvancedFindPanelController.m',
        'return self == controller.findFieldView ? controller.replaceFieldView : controller.findFieldView;',
        'return self == controller.findFieldView ? controller.replaceFieldView : nil;'),
    'Shift-Tab stays in the find field': ('TSAdvancedFindPanelController.m',
        '        [self.window makeFirstResponder:other];\n    else\n        [self.window selectPreviousKeyView:self];',
        '        [self.window makeFirstResponder:self];\n    else\n        [self.window selectPreviousKeyView:self];'),
    'Control-Tab does nothing in the fields': ('TSAdvancedFindPanelController.m',
        '- (void)insertTab:(id)sender\n', '- (void)selectNextKeyView:(id)sender {}\n- (void)insertTab:(id)sender\n'),
    'the panel ignores the setting of Settings': ('TSAdvancedFindPanelController.m',
        'BOOL floats = self.findController.settings.panelFloats || ', 'BOOL floats = '),
    'the panel stays under a floating target': ('TSAdvancedFindPanelController.m',
        ' || TSAdvancedFindController.targetTextView.window.level > NSNormalWindowLevel;', ';'),
    'Multiple Replace… does not open the window': ('TSAdvancedFindPanelController+Actions.m', '        [menu showMultipleReplace:sender];', '        (void)menu;'),
    'Multiple Replace… is not in the row': ('TSAdvancedFindPanelController.m',
        '[NSStackView stackViewWithViews:@[findAll, replaceAll, self.multipleReplaceButton]]', '[NSStackView stackViewWithViews:@[findAll, replaceAll]]'),
    'the panel keeps its old smallest width': ('TSAdvancedFindPanelController.m',
        'self.window.contentMinSize = NSMakeSize(MAX(560, content.fittingSize.width), 250);', 'self.window.contentMinSize = NSMakeSize(560, 250);'),
    'highlights are drawn before the background': ('TSLayoutManager.m',
        '\t[super drawBackgroundForGlyphRange:glyphsToShow atPoint:origin];\n\t[TSAdvancedFindHighlights drawInLayoutManager:self forGlyphRange:glyphsToShow atPoint:origin];',
        '\t[TSAdvancedFindHighlights drawInLayoutManager:self forGlyphRange:glyphsToShow atPoint:origin];\n\t[super drawBackgroundForGlyphRange:glyphsToShow atPoint:origin];'),
    'highlights do not follow edits': ('TSAdvancedFindHighlights.m',
        '    if (!(storage.editedMask & NSTextStorageEditedCharacters))\n        return;\n', '    if (YES)\n        return;\n'),
    'TSLayoutManager draws no highlights': ('TSLayoutManager.m',
        '\t[TSAdvancedFindHighlights drawInLayoutManager:self forGlyphRange:glyphsToShow atPoint:origin];\n', ''),
    'replacements are not registered for undo': ('TSAdvancedFindController.m',
        '    if (![textView shouldChangeTextInRanges:ranges replacementStrings:strings])\n        return NO;\n', ''),
    'read-only text views take replacing': ('TSAdvancedFindController.m', '            return textView.isEditable && !TSTextViewRefusesReplacing(textView);', '            return YES;'),
    'Find and Replace… is not routed': ('TSAdvancedFindController.m', '        case TSAdvancedFindActionShowReplacePanel:\n            if', '            if'),
    'the panel\'s field keeps the Find menu': ('TSAdvancedFindPanelController.m',
        '    if (controller && (item.action == @selector(performFindPanelAction:)', '    if (NO && (item.action == @selector(performFindPanelAction:)'),
    'the buttons ignore a read-only target': ('TSAdvancedFindPanelController+Actions.m',
        '    return target ? [self.findController validateAction:action forTextView:target] : self.findController.runningTask == nil;', '    return YES;'),
    'TSTextView keeps the Find menu': ('TSTextView.m', '\tif (advancedFind)\n\t\t[advancedFind performFindPanelAction:sender inTextView:self];\n\telse\n\t\t[super performFindPanelAction:sender];',
        '\t[super performFindPanelAction:sender];'),
    'TSTextView routes whatever the find method': ('TSAdvancedFindTextView.m', '    if ([defaults integerForKey:TSFindMethodKey] != TSFindMethodAdvancedPanel)\n        return nil;\n', ''),
    'TSTextView validates Find and Replace… itself': ('TSTextView.m', 'if (advancedFind && ([anItem action] == @selector(performFindPanelAction:) || [anItem action] == @selector(performTextFinderAction:)))',
        'if (advancedFind && [anItem action] == @selector(performFindPanelAction:))'),
    'ConvertLF is ignored': ('TSAdvancedFindTextView.m', 'return [NSUserDefaults.standardUserDefaults boolForKey:TSConvertLFKey] ? @"\\n" : nil;', 'return @"\\n";'),
    'Find Selected Text escapes only metacharacters': ('TSAdvancedFindController.m',
        '    if (!extended && !yen)\n        return escaped;', '    return escaped;'),
    'Find Selected Text escapes a literal pattern': ('TSAdvancedFindController.m',
        'if (!(options & TSRegexFindRegularExpression) || (options & TSRegexFindIgnoreMetacharacters))', 'if (!(options & TSRegexFindRegularExpression))'),
    'Find Selected Text leaves the directional marks': ('TSAdvancedFindController.m', '    [whitespace addCharactersInString:@"\\u200E\\u200F"];\n', ''),
    'the line ending is not put into the find string': ('TSAdvancedFindController.m',
        'NSString *findString = lineEnding ? TSRegexStringWithLineEnding(self.settings.findString, lineEnding) : self.settings.findString;',
        'NSString *findString = self.settings.findString;'),
    'Replace All leaves the text where it jumped': ('TSAdvancedFindController+Tasks.m',
        '    [clip scrollToPoint:NSMakePoint(x, y)];\n', ''),
    'a later undo steals the Replace All scroll hold': ('TSAdvancedFindController+Tasks.m',
        '            if (undo.isUndoing && skip)\n                [TSRedoHolds setObject:@(skip.integerValue + 1) forKey:undo];\n',
        '            if (undo.isUndoing && skip)\n                ;\n'),
    'a width change draws the left edge': ('TSAdvancedFindTextView.m',
        '    if (TSClipHeld())\n        rect.origin = self.bounds.origin;\n', ''),
    'the documents keep the clip view of AppKit': ('TSTextView.m', '    TSAdvancedFindHoldScrollsOf(self);\n', ''),
    'the Experiment keeps the clip view of AppKit': ('ScrapTextView.m', '    TSAdvancedFindHoldScrollsOf(self);\n', ''),
    'the console and the log are held too': ('TSAdvancedFindTextView.m',
        '    if (!self.refusesReplacing)\n        TSAdvancedFindHoldScrollsOf(self);\n', '    TSAdvancedFindHoldScrollsOf(self);\n'),
    'Replace All lays the document out twice': ('TSAdvancedFindController+Tasks.m',
        '        TSRestoreClipOrigin(keptAnchors);\n',
        '        TSFinishPlace(keptAnchors);\n'),
    # The recent searches (#94)
    'Replace notes what it did not replace': ('TSAdvancedFindController.m',
        '    TSAdvancedFindRecentSearch *search = [self.settings currentSearchReplacing:YES];\n    TSRegexSearch *find',
        '    TSAdvancedFindRecentSearch *search = [self.settings currentSearchReplacing:YES];\n    [self.settings noteSearch:search];\n    TSRegexSearch *find'),
    'Replace & Find notes the search after the replacement': ('TSAdvancedFindController.m', 'quiet:NO notes:!replaced after:', 'quiet:NO notes:YES after:'),
    'Replace All notes before it has replaced': ('TSAdvancedFindController+Tasks.m',
        '    TSAdvancedFindRecentSearch *search = [self.settings currentSearchReplacing:YES];\n',
        '    TSAdvancedFindRecentSearch *search = [self.settings currentSearchReplacing:YES];\n    [self.settings noteSearch:search];\n'),
    'a search started before Clear Recent Searches is noted': ('TSAdvancedFindSettings.m',
        'if (noted.searchGeneration == self.searchGeneration) {', 'if (YES) {'),
    'a search started with nothing kept is noted later': ('TSAdvancedFindSettings.m',
        'search.searchGeneration = self.historyLimit > 0 ? self.searchGeneration : NSUIntegerMax;', 'search.searchGeneration = self.searchGeneration;'),
    'a limit of 0 lets running searches be noted': ('TSAdvancedFindSettings.m', '        self.searchGeneration++;\n        self.replaceGeneration++;\n    }\n', '    }\n'),
    'a search put back keeps the replacement field': ('TSAdvancedFindSettings.m',
        'NSString *replaceString = search.replaceString ?: @"";', 'NSString *replaceString = search.replaceString ?: _replaceString;'),
    'a record keeps unknown option bits': ('TSAdvancedFindSettings.m', '_options = options & TSAdvancedFindRecordedOptions;', '_options = options;'),
    'a record reads a Boolean as an integer': ('TSAdvancedFindSettings.m',
        'return [value isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()',
        'return [value isKindOfClass:[NSNumber class]]'),
    'a search with a syntax is read': ('TSAdvancedFindSettings.m',
        'if ((replace == nil) != (syntax == nil) || (replace && ![replace isKindOfClass:[NSString class]]))',
        'if (replace && ![replace isKindOfClass:[NSString class]])'),
    'CRLF shows as two marks': ('TSAdvancedFindPanelController+History.m', '@[@"\\r\\n", @"\\r", @"\\n",', '@[@"\\r", @"\\n", @"\\r\\n",'),
    'a replacement compared with a search of the same string raises': ('TSAdvancedFindSettings.m',
        '    if (replace != nil && otherReplace != nil) {\n        NSString *mine = replace, *theirs = otherReplace;\n        sameReplacement = [mine isEqualToString:theirs];\n    }\n',
        '    if (replace != nil) sameReplacement = [replace isEqualToString:otherReplace ?: (id)NSNull.null];\n'),
    'the menu of recent searches has no views': ('TSAdvancedFindPanelController+History.m',
        '            item.view = [[TSRecentSearchMenuItemView alloc] initWithSearch:search width:MAX(width, 220)];\n', ''),
    'choosing a recent search puts back only the find string': ('TSAdvancedFindPanelController+History.m',
        '    [self.settings restoreRecentSearch:search];', '    self.settings.findString = search.findString;'),
    'the tooltip leaves out the other options': ('TSAdvancedFindPanelController+History.m',
        '        [tip addObjectsFromArray:TSOtherConditions(search)];\n', ''),
    # #94 audit, round 1
    'the tooltip describes only the kind of search in use': ('TSAdvancedFindOptionsForm.m',
        '    if (options & TSRegexFindRegularExpression) {\n        if (regex) [lines addObject:regex];\n        if (syntaxLine) [lines addObject:syntaxLine];\n        if (text) [lines addObject:text];',
        '    if (options & TSRegexFindRegularExpression) {\n        if (regex) [lines addObject:regex];\n        if (syntaxLine) [lines addObject:syntaxLine];\n        text = nil;'),
    'a text search does not describe its regular expression options': ('TSAdvancedFindOptionsForm.m',
        '        if (text) [lines addObject:text];\n        if (regex) [lines addObject:regex];',
        '        if (text) [lines addObject:text];'),
    'the syntax of a text replacement is not described': ('TSAdvancedFindOptionsForm.m',
        '        if (regex) [lines addObject:regex];\n        if (syntaxLine) [lines addObject:syntaxLine];\n    }',
        '        if (regex) [lines addObject:regex];\n    }'),
    'a record of a later version is dropped': ('TSAdvancedFindSettings.m', '        if (TSIsLaterRecord(item))\n', '        if (NO)\n'),
    'Replace All notes the fields as they are when it ends': ('TSAdvancedFindController+Tasks.m',
        '        [self.settings noteSearch:search];\n        NSUndoManager *undo = textView.undoManager;',
        '        [self.settings noteSearch:[self.settings currentSearchReplacing:YES]];\n        NSUndoManager *undo = textView.undoManager;'),
    'a floating-point number is read as an option': ('TSAdvancedFindSettings.m',
        '        && !CFNumberIsFloatType((__bridge CFNumberRef)value);', ';'),
    # #94: Return and Enter in the menu of recent searches
    'Return does not choose the highlighted recent search': ('TSAdvancedFindPanelController+History.m',
        '    if (self.selected)\n        [self chooseItem];\n}', '}'),
    'Return chooses a recent search that is not highlighted': ('TSAdvancedFindPanelController+History.m',
        '    if (self.selected)\n        [self chooseItem];\n}', '    [self chooseItem];\n}'),
    'Enter on the keypad does not choose': ('TSAdvancedFindPanelController+History.m',
        'character == NSCarriageReturnCharacter || character == NSEnterCharacter;', 'character == NSCarriageReturnCharacter;'),
    'every recent search takes the keys, so the menu opens with one highlighted': ('TSAdvancedFindPanelController+History.m',
        '- (BOOL)acceptsFirstResponder { return self.selected; }', '- (BOOL)acceptsFirstResponder { return YES; }'),
    'a recent search keeps the other keys from the menu': ('TSAdvancedFindPanelController+History.m',
        '    if (!TSIsChooseKey(event)) {\n        [super keyDown:event];\n        return;\n    }', '    if (!TSIsChooseKey(event))\n        return;'),
    'no recent search takes the keys': ('TSAdvancedFindPanelController+History.m',
        '- (BOOL)acceptsFirstResponder { return self.selected; }', '- (BOOL)acceptsFirstResponder { return NO; }'),
}


ROUTING = r'''
// The routing of TSTextView (Sources/Editor/TSTextView.m), taken verbatim: with FindMethod 3 the Find menu reaches the
// shared Advanced Find controller, otherwise NSTextView's own find.
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSFindInterface.h"
#import "TSAdvancedFindPanelController.h"
#import "TSAdvancedFindTextView.h"
#undef SUD
#define SUD TSIsolatedAppKitDefaults
static NSString *FindMethodKey = @"FindMethod", *ConvertLFKey = @"ConvertLF";
static BOOL g_canRegisterCommandCompletion = NO;
static int failures;
static void Check(BOOL ok, const char *what) { if (!ok) { fprintf(stderr, "FAIL: %s\n", what); failures++; } }
// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}
// Copy with Style is validated before the find menu; its commands are checked by run-styled-copy.py.
#import "TSStyledCopy.h"
@interface RoutingTextView : NSTextView
@property (weak) id document;
- (BOOL)validateEditTextCommand:(NSMenuItem *)item enabled:(BOOL *)enabled;
- (void)registerForCommandCompletion:(id)sender;
@end
@implementation RoutingTextView
- (BOOL)validateEditTextCommand:(NSMenuItem *)item enabled:(BOOL *)enabled { return NO; }
- (void)registerForCommandCompletion:(id)sender {}
METHODS
@end
static NSMutableArray<NSNumber *> *performed;
static NSUInteger textViewFinds, validations;
static BOOL RecordPerform(id self, SEL _cmd, NSInteger action, NSTextView *view) { [performed addObject:@(action)]; return YES; }
static void RecordTextViewFind(id self, SEL _cmd, id sender) { textViewFinds++; }
static IMP originalValidate;
static BOOL CountValidate(id self, SEL _cmd, NSInteger action, NSTextView *view) { validations++; return ((BOOL (*)(id, SEL, NSInteger, NSTextView *))originalValidate)(self, _cmd, action, view); }
static NSMenuItem *Item(SEL action, NSInteger tag) { NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""]; item.tag = tag; return item; }
int main(void)
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own.
        NSSetUncaughtExceptionHandler(FailOnException);
        performed = [NSMutableArray array];
        method_setImplementation(class_getInstanceMethod(TSAdvancedFindController.class, @selector(performAction:inTextView:)), (IMP)RecordPerform);
        method_setImplementation(class_getInstanceMethod(NSTextView.class, @selector(performFindPanelAction:)), (IMP)RecordTextViewFind);
        method_setImplementation(class_getInstanceMethod(NSTextView.class, @selector(performTextFinderAction:)), (IMP)RecordTextViewFind);
        Method validate = class_getInstanceMethod(TSAdvancedFindController.class, @selector(validateAction:forTextView:));
        originalValidate = method_setImplementation(validate, (IMP)CountValidate);
        RoutingTextView *view = [[RoutingTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
        view.string = @"text";
        for (NSNumber *method in @[@0, @1, @2]) {
            [SUD setInteger:method.integerValue forKey:FindMethodKey];
            [view performFindPanelAction:Item(@selector(performFindPanelAction:), NSFindPanelActionNext)];
            [view performTextFinderAction:Item(@selector(performTextFinderAction:), NSTextFinderActionShowReplaceInterface)];
            [view validateMenuItem:Item(@selector(performFindPanelAction:), NSFindPanelActionReplaceAll)];
        }
        Check(textViewFinds == 6 && performed.count == 0 && validations == 0, "with another find method, the Find menu stays with NSTextView");
        [SUD setInteger:TSFindMethodAdvancedPanel forKey:FindMethodKey];
        [view performFindPanelAction:Item(@selector(performFindPanelAction:), NSFindPanelActionNext)];
        [view performTextFinderAction:Item(@selector(performTextFinderAction:), NSTextFinderActionShowReplaceInterface)];
        [view performFindPanelAction:Item(@selector(performFindPanelAction:), NSFindPanelActionSetFindString)];
        Check(textViewFinds == 6 && [performed isEqualToArray:@[@2, @12, @7]], "with the Advanced Find panel, Find Next, Find and Replace… and Use Selection for Find reach its controller");
        view.editable = NO;
        Check(![view validateMenuItem:Item(@selector(performFindPanelAction:), NSFindPanelActionReplaceAll)] && validations == 1, "the menu is validated by the controller: no Replace All in a read-only view");
        Check([view validateMenuItem:Item(@selector(performTextFinderAction:), NSTextFinderActionShowReplaceInterface)], "Find and Replace… is enabled");
        Check(TSAdvancedFindPanelController.sharedPanelController.findController == TSAdvancedFindController.sharedController, "the shared panel works on the shared controller");
        NSString *_Nullable (^lineEnding)(NSTextView *) = TSAdvancedFindController.sharedController.lineEndingHandler;
        [SUD setBool:YES forKey:ConvertLFKey];
        Check(lineEnding && [lineEnding(view) isEqualToString:@"\n"], "with ConvertLF on, the find string and the replacements take LF");
        [SUD setBool:NO forKey:ConvertLFKey];
        Check(lineEnding && lineEnding(view) == nil, "with ConvertLF off, their line endings are kept");
        Check(!TSAdvancedFindPanelController.sharedPanelController.window.isVisible, "nothing is shown");
        if (failures)
            return 1;
        puts("PASS routing of TSTextView");
    }
    return 0;
}
'''


def text_view_methods(text):
    def method(signature):
        start = text.index(signature)
        return text[start:text.index('\n}\n', start) + 3]
    return ''.join(method(s) for s in ['- (BOOL)validateMenuItem:(NSMenuItem *)anItem\n', '- (nullable TSAdvancedFindController *)advancedFindController\n',
                                         '- (void)performFindPanelAction:(id)sender\n', '- (void)performTextFinderAction:(id)sender\n'])


def build(tmp, sources):
    """A small application bundle, so the strings tables are found as in TeXShop.app."""
    app = tmp / 'Probe.app'
    resources = app / 'Contents/Resources'
    (app / 'Contents/MacOS').mkdir(parents=True)
    for language in LANGUAGES:
        (resources / f'{language}.lproj').mkdir(parents=True)
        for table in ['AdvancedFind.strings', 'AdvancedFindEngine.strings']:
            shutil.copy(root / 'Resources/Interfaces' / f'{language}.lproj' / table, resources / f'{language}.lproj' / table)
    localizations = ''.join(f'<string>{l}</string>' for l in LANGUAGES)
    (app / 'Contents/Info.plist').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.texshop.test.AdvancedFindPanel</string>
<key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array>{localizations}</array></dict></plist>''')
    globals_m = source_file(root, 'globals.m').read_text(encoding='latin1')
    keys = dict(re.findall(r'^NSString \*(\w+Key)\s*=\s*(@"[^"]*");', globals_m, re.M))
    marker_keys = '\n'.join(f'NSString *{k} = {keys[k]};' for k in [
        'showSpaceCharacterKey', 'showFullwidthSpaceCharacterKey', 'showTabCharacterKey', 'showNewLineCharacterKey',
        'SpaceCharacterKindKey', 'FullwidthSpaceCharacterKindKey', 'TabCharacterKindKey', 'NewLineCharacterKindKey'])
    (tmp / 'keys.m').write_text('#import <Cocoa/Cocoa.h>\n' + marker_keys + '\nBOOL atLeastMonterey = YES, atLeastSonoma = YES;\n')
    probe = app / 'Contents/MacOS/probe'
    (tmp / 'routing.m').write_text(ROUTING.replace('METHODS', text_view_methods((sources / 'TSTextView.m').read_text(encoding='latin1'))))
    finds = [str(p) for p in sorted(sources.glob('*.m')) if p.name not in ('TSLayoutManager.m', 'TSTextView.m', 'ScrapTextView.m')] + list(map(str, advanced_find_syntax_sources(root)))
    compile_probe(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-mmacosx-version-min=14.6', '-Wall', '-Wno-unused-parameter', '-Wno-unused-function',
                   '-Wno-undeclared-selector', '-I', str(sources), *include_args(root), '-I', str(root / 'Tests'), '-framework', 'Cocoa',
                   str(tmp / 'routing.m'), *finds, '-o', str(app / 'Contents/MacOS/routing')])
    compile_probe(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-mmacosx-version-min=14.6', '-Wall', '-Wno-unused-parameter',
                   '-Wno-deprecated-declarations', '-I', str(sources), *include_args(root), '-I', str(root / 'Tests'),
                   '-framework', 'Cocoa', str(root / 'Tests/AdvancedFindPanel.m'), str(tmp / 'keys.m'),
                   *map(str, sorted(p for p in sources.glob('*.m') if p.name not in ('TSTextView.m', 'ScrapTextView.m'))), *map(str, advanced_find_syntax_sources(root)),
                   '-o', str(probe)])
    return probe


def compile_probe(argv):
    """Compiles a probe; one that does not compile stops the test as broken, not failed."""
    result = subprocess.run(argv, capture_output=True, text=True)
    if result.returncode:
        broken('the probe did not compile: ' + result.stderr[-2000:])


def first_failure(results):
    """The first FAIL line of a probe that failed a check."""
    return next(line.strip() for r in results if probe_check_failed(r)
                for line in (r.stdout + r.stderr).splitlines() if line.lstrip().startswith('FAIL'))


def detected(name, results):
    """Whether a check failed in one of the runs with the mutation `name`. When none did, a run that stopped
    without a failed check (a signal, an error) ends the test as broken: a crash is not a detection."""
    if any(probe_check_failed(r) for r in results):
        return True
    return any([require_failed_check(name, r) for r in results])


def run(probe, mode, language='en', images=None):
    command = [str(probe), mode, *([str(images)] if images else []), '-AppleLanguages', f'({language})']
    if mode == 'routing':
        command = [str(probe.with_name('routing'))]
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        broken(f'the probe ({mode}, {language}) did not end within 120 seconds')


def copy_sources(tmp):
    sources = tmp / 'sources'
    sources.mkdir()
    for path in [*(root / 'Sources/Find').glob('*.[mh]'), source_file(root, 'TSLayoutManager.m'), source_file(root, 'TSLayoutManager.h'),
                 source_file(root, 'TSTextView.m'), source_file(root, 'ScrapTextView.m')]:
        shutil.copy(path, sources / path.name)
    return sources


def static_checks(sources):
    """The text views that Replace All works in get the clip view it can hold still (#72)."""
    problems = []
    def awake(name):
        text = (sources / name).read_text(encoding='latin1')
        start = text.index('- (void)awakeFromNib\n')
        return text[start:text.index('\n}\n', start)]
    if 'TSAdvancedFindHoldScrollsOf(self);' not in awake('TSTextView.m'):
        problems.append('FAIL: the source text views do not get the clip view that Replace All holds')
    if 'TSAdvancedFindHoldScrollsOf(self);' not in awake('ScrapTextView.m'):
        problems.append("FAIL: the Experiment's text view does not get the clip view that Replace All holds")
    if 'if (!self.refusesReplacing)\n        TSAdvancedFindHoldScrollsOf(self);' not in awake('TSAdvancedFindTextView.m'):
        problems.append('FAIL: a text view from a nib does not get the held clip view, or the console and the log get it too')
    return problems


def check_mutation(name):
    """Breaks one rule in a copy of the sources; a line that starts with PASS when a check of the test fails.
    A mutation that cannot be made, or a probe that does not build or stops without a failed check, ends the test."""
    file, old, new = MUTATIONS[name]
    with tempfile.TemporaryDirectory(prefix='texshop-advanced-find-mutation-') as mtmp:
        mtmp = Path(mtmp)
        sources = copy_sources(mtmp)
        (sources / file).write_text(replace_counted((sources / file).read_text(), old, new, name))
        problems = static_checks(sources)
        if problems:
            return f'PASS: detected mutation {name!r}: {problems[0]}'
        mprobe = build(mtmp, sources)
        results = [run(mprobe, 'behavior'), run(mprobe, 'routing'), run(mprobe, 'panel')]
        if not detected(name, results):
            return f'FAIL: mutation {name!r} was not detected'
        return f'PASS: detected mutation {name!r}: {first_failure(results)}'


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--image', type=Path)
    parser.add_argument('--image-all-languages', action='store_true', help='images in all 12 languages, not only English, German and Japanese')
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--mutation', action='append', default=[], help='only this mutation (may be given more than once)')
    parser.add_argument('--jobs', type=int, default=4, help='mutations checked at the same time')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='texshop-advanced-find-panel-') as tmp:
        tmp = Path(tmp)
        sources = copy_sources(tmp)
        problems = static_checks(sources)
        if problems:
            sys.exit('\n'.join(problems))
        print('PASS: the source and Experiment text views get the clip view that Replace All holds; the console and the log do not')
        probe = build(tmp, sources)
        for mode in ['behavior', 'routing']:
            result = run(probe, mode)
            print(result.stdout + result.stderr, end='')
            if result.returncode:
                sys.exit(f'FAIL: {mode}')
        project = (root / 'TeXShop.xcodeproj/project.pbxproj').read_text()
        for table in ['AdvancedFind.strings', 'AdvancedFindEngine.strings']:
            if len(re.findall(r'path = "?[\w-]+\.lproj/' + re.escape(table) + '"?;', project)) != len(LANGUAGES) or f'/* {table} in Resources */,' not in project:
                sys.exit(f'FAIL: {table} is not in the application in all 12 languages')
        print('PASS: both tables are in the application in all 12 languages')
        for language in LANGUAGES:
            images = args.image if args.image and (args.image_all_languages or language in ('en', 'de', 'ja')) else None
            result = run(probe, 'panel', language, images)
            print(result.stdout + result.stderr, end='')
            if result.returncode:
                sys.exit(f'FAIL: the panel in {language}')
        if args.image:
            print(f'images in {args.image}')
        if args.mutations or args.mutation:
            names = args.mutation or list(MUTATIONS)
            unknown = [name for name in names if name not in MUTATIONS]
            if unknown:
                sys.exit(f'FAIL: no mutation named {unknown!r}')
            with ThreadPoolExecutor(max_workers=args.jobs) as pool:
                outcomes = list(pool.map(check_mutation, names))
            for line in outcomes:
                print(line)
            if any(line.startswith('FAIL') for line in outcomes):
                sys.exit('FAIL: mutations')
    print('PASS: Advanced Find panel')


if __name__ == '__main__':
    main()
