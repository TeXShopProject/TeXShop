// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSAdvancedFindController+Private.h"
#import "TSAdvancedFindMatchCache.h"
#import "TSAdvancedFindHighlights.h"
#import "TSRegexSearch.h"
#import "TSAdvancedFindTextView.h"

/// The panel's own strings are in AdvancedFind.strings; the engine's error messages in AdvancedFindEngine.strings.
NSString *TSAdvancedFindLocalized(NSString *key, NSString *english)
{
    return [NSBundle.mainBundle localizedStringForKey:key value:english table:@"AdvancedFind"];
}
#define TSLocalized TSAdvancedFindLocalized

/// A find string that finds `text` as it is with `options`. A regular expression escapes its metacharacters, unless
/// the pattern is read literally already; with spaces and # comments ignored, the white space (with the directional
/// marks ICU skips as well) and # are written as code points, and so is ¥ when it stands for a backslash.
NSString *TSAdvancedFindPatternFindingText(NSString *text, TSRegexFindOptions options)
{
    if (!(options & TSRegexFindRegularExpression) || (options & TSRegexFindIgnoreMetacharacters))
        return text;
    NSString *escaped = [NSRegularExpression escapedPatternForString:text];
    BOOL extended = (options & TSRegexFindAllowCommentsAndWhitespace) != 0;
    BOOL yen = (options & TSRegexFindYenIsBackslash) != 0;
    if (!extended && !yen)
        return escaped;
    // What ICU skips in such a pattern (Pattern_White_Space): Foundation's white space and line breaks, and the
    // left-to-right and right-to-left marks.
    NSMutableCharacterSet *whitespace = [NSCharacterSet.whitespaceAndNewlineCharacterSet mutableCopy];
    [whitespace addCharactersInString:@"\u200E\u200F"];
    NSMutableString *result = [NSMutableString stringWithCapacity:escaped.length];
    for (NSUInteger i = 0; i < escaped.length; i++) {
        unichar c = [escaped characterAtIndex:i];
        if ((extended && (c == '#' || [whitespace characterIsMember:c])) || (yen && c == 0x00A5))
            [result appendFormat:@"\\x{%X}", (unsigned)c];
        else
            CFStringAppendCharacters((__bridge CFMutableStringRef)result, &c, 1); // one unit: a surrogate stays whole
    }
    return result;
}

NSNotificationName const TSAdvancedFindTaskDidChangeNotification = @"TSAdvancedFindTaskDidChange";

@implementation TSAdvancedFindController

static __weak id<TSTeXRootSearchActions> TSTeXRootSearchTarget;

+ (nullable id<TSTeXRootSearchActions>)texRootSearchTarget { return TSTeXRootSearchTarget; }
+ (void)setTexRootSearchTarget:(nullable id<TSTeXRootSearchActions>)target { TSTeXRootSearchTarget = target; }

+ (TSAdvancedFindController *)sharedController
{
    static TSAdvancedFindController *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        TSAdvancedFindSettings *settings = [[TSAdvancedFindSettings alloc] initWithDefaults:NSUserDefaults.standardUserDefaults
                                                                        findPasteboard:[NSPasteboard pasteboardWithName:NSPasteboardNameFind]];
        shared = [[TSAdvancedFindController alloc] initWithSettings:settings];
    });
    return shared;
}

- (instancetype)initWithSettings:(TSAdvancedFindSettings *)settings
{
    if ((self = [super init])) {
        _settings = settings;
        _beepHandler = ^{ NSBeep(); };
        _sheetDelay = 0.4;
    }
    return self;
}

- (void)setRunningTask:(nullable TSAdvancedFindTask *)runningTask
{
    _runningTask = runningTask;
    [NSNotificationCenter.defaultCenter postNotificationName:TSAdvancedFindTaskDidChangeNotification object:self];
}

#pragma mark Validation

/// The console and the log may be edited, but show TeX's output: nothing is replaced in them.
static BOOL TSTextViewRefusesReplacing(NSTextView *textView)
{
    if (![textView isKindOfClass:TSAdvancedFindTextView.class])
        return NO;
    TSAdvancedFindTextView *findTextView = (TSAdvancedFindTextView *)textView; // Swift: textView as? TSAdvancedFindTextView
    return findTextView.refusesReplacing;
}

- (BOOL)validateAction:(TSAdvancedFindAction)action forTextView:(NSTextView *)textView
{
    if (self.runningTask) // one task at a time; the text views are read-only meanwhile
        return action == TSAdvancedFindActionShowFindPanel || action == TSAdvancedFindActionShowReplacePanel
            || action == TSAdvancedFindActionHidePanel || action == TSAdvancedFindActionHideReplacePanel;
    switch (action) {
        case TSAdvancedFindActionShowFindPanel:
        case TSAdvancedFindActionShowReplacePanel:
        case TSAdvancedFindActionHidePanel:
        case TSAdvancedFindActionHideReplacePanel:
        case TSAdvancedFindActionUnhighlight:
            return YES;
        case TSAdvancedFindActionNext:
        case TSAdvancedFindActionPrevious:
        case TSAdvancedFindActionSelectAll:
        case TSAdvancedFindActionSelectAllInSelection:
        case TSAdvancedFindActionHighlight:
        case TSAdvancedFindActionFindAll:
        case TSAdvancedFindActionJumpToSelection:
            return textView.isSelectable;
        case TSAdvancedFindActionSetFindString:
        case TSAdvancedFindActionSetReplaceString:
        case TSAdvancedFindActionFindSelectedText:
            return textView.isSelectable && textView.selectedRange.length > 0;
        case TSAdvancedFindActionReplace:
        case TSAdvancedFindActionReplaceAndFind:
        case TSAdvancedFindActionReplaceAll:
        case TSAdvancedFindActionReplaceAllInSelection:
            return textView.isEditable && !TSTextViewRefusesReplacing(textView);
    }
    return NO;
}

#pragma mark Actions

- (BOOL)performAction:(TSAdvancedFindAction)action inTextView:(NSTextView *)textView
{
    if (![self validateAction:action forTextView:textView]) {
        self.beepHandler();
        return NO;
    }
    switch (action) {
        case TSAdvancedFindActionShowFindPanel:
        case TSAdvancedFindActionShowReplacePanel:
            if (self.showPanelHandler)
                self.showPanelHandler(action == TSAdvancedFindActionShowReplacePanel);
            return YES;
        case TSAdvancedFindActionHidePanel:
        case TSAdvancedFindActionHideReplacePanel:
            if (self.hidePanelHandler)
                self.hidePanelHandler();
            return YES;
        case TSAdvancedFindActionNext:
            return [self findForward:YES inTextView:textView includingSelection:NO];
        case TSAdvancedFindActionPrevious:
            return [self findForward:NO inTextView:textView includingSelection:NO];
        case TSAdvancedFindActionReplace:
            return [self replaceInTextView:textView];
        case TSAdvancedFindActionReplaceAndFind:
            // One beep at most: a selection that is not a match is left as it is, and only the search for the next
            // match beeps when there is none. An invalid find string beeps once and stops there.
            // A replacement is noted as a replacement only; the search for the next match that follows it is not noted.
            {
                // An empty match that was replaced is found again after the text put in its place (a look-ahead goes
                // with the text that it looks at): the search goes on to the next one.
                NSUInteger emptyMatch = NSNotFound;
                BOOL replaced = [self replaceInTextView:textView quietly:YES emptyMatchNowAt:&emptyMatch];
                if (!replaced && ![self searchForTextView:textView inSelection:NO quiet:YES])
                    return [self searchForTextView:textView inSelection:NO quiet:NO] != nil;
                return [self findForward:YES inTextView:textView includingSelection:NO quiet:NO notes:!replaced skippingEmptyMatchAt:emptyMatch];
            }
        case TSAdvancedFindActionReplaceAll:
            return [self replaceAllInTextView:textView inSelection:self.settings.inSelection];
        case TSAdvancedFindActionReplaceAllInSelection:
            return [self replaceAllInTextView:textView inSelection:YES];
        case TSAdvancedFindActionSelectAll:
            return [self selectAllInTextView:textView inSelection:self.settings.inSelection];
        case TSAdvancedFindActionSelectAllInSelection:
            return [self selectAllInTextView:textView inSelection:YES];
        case TSAdvancedFindActionSetFindString:
            self.settings.findString = [textView.string substringWithRange:textView.selectedRange];
            [self stringsChanged];
            return YES;
        case TSAdvancedFindActionSetReplaceString:
            self.settings.replaceString = [textView.string substringWithRange:textView.selectedRange];
            [self stringsChanged];
            return YES;
        case TSAdvancedFindActionFindSelectedText: {
            // The selection is searched for as it is, whatever the regular expression setting.
            NSString *selected = [textView.string substringWithRange:textView.selectedRange];
            self.settings.findString = TSAdvancedFindPatternFindingText(selected, self.settings.options);
            [self stringsChanged];
            return [self findForward:YES inTextView:textView includingSelection:NO];
        }
        case TSAdvancedFindActionHighlight:
            return [self highlightInTextView:textView];
        case TSAdvancedFindActionUnhighlight:
            [self removeHighlightsInTextView:textView];
            return YES;
        case TSAdvancedFindActionFindAll:
            return [self findAllInTextView:textView];
        case TSAdvancedFindActionJumpToSelection:
            [textView scrollRangeToVisible:textView.selectedRange];
            [textView showFindIndicatorForRange:textView.selectedRange];
            return YES;
    }
    return NO;
}

- (BOOL)incrementalSearchInTextView:(NSTextView *)textView
{
    if (self.settings.findString.length == 0 || self.runningTask) // typing in the find field while a task runs moves nothing
        return NO;
    return [self findForward:YES inTextView:textView includingSelection:YES quiet:YES];
}

#pragma mark Searching

- (void)report:(NSString *)message isError:(BOOL)isError
{
    if (self.statusHandler)
        self.statusHandler(message, isError);
}

- (void)stringsChanged
{
    if (self.stringsChangedHandler)
        self.stringsChangedHandler();
}

- (nullable TSRegexSearch *)searchForTextView:(NSTextView *)textView inSelection:(BOOL)inSelection quiet:(BOOL)quiet
{
    NSError *error = nil;
    // The find string is put into the document's line ending, as the replaced text is (CotEditor does the same).
    NSString *lineEnding = self.lineEndingHandler ? self.lineEndingHandler(textView) : nil;
    NSString *findString = lineEnding ? TSRegexStringWithLineEnding(self.settings.findString, lineEnding) : self.settings.findString;
    TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:findString options:self.settings.options error:&error];
    NSArray<NSValue *> *selection = textView.selectedRanges;
    TSRegexSearch *find = pattern ? [[TSRegexSearch alloc] initWithString:textView.string pattern:pattern lineEnding:lineEnding
                                                           selectedRanges:selection inSelection:inSelection error:&error] : nil;
    if (!find && !quiet) {
        self.beepHandler();
        if (error.code == TSRegexFindErrorInvalidPattern && self.showPanelHandler)
            self.showPanelHandler(NO);
        [self report:error.localizedDescription isError:YES];
    }
    return find;
}

- (void)reportPosition:(NSRange)range inMatches:(NSArray<NSValue *> *)matches wrapped:(BOOL)wrapped
{
    NSUInteger index = [matches indexOfObject:[NSValue valueWithRange:range]];
    NSString *format = TSLocalized(@"AdvancedFind.Position", @"%1$lu of %2$lu");
    NSString *message = [NSString stringWithFormat:format, (unsigned long)index + 1, (unsigned long)matches.count];
    if (wrapped)
        message = [message stringByAppendingFormat:@" %@", TSLocalized(@"AdvancedFind.Wrapped", @"(wrapped)")];
    [self report:message isError:NO];
}

- (BOOL)findForward:(BOOL)forward inTextView:(NSTextView *)textView includingSelection:(BOOL)includingSelection
{
    return [self findForward:forward inTextView:textView includingSelection:includingSelection quiet:NO];
}

- (BOOL)findForward:(BOOL)forward inTextView:(NSTextView *)textView includingSelection:(BOOL)includingSelection quiet:(BOOL)quiet
{
    return [self findForward:forward inTextView:textView includingSelection:includingSelection quiet:quiet notes:!quiet];
}

/// `notes`: the search goes into the recent searches.
- (BOOL)findForward:(BOOL)forward inTextView:(NSTextView *)textView includingSelection:(BOOL)includingSelection quiet:(BOOL)quiet notes:(BOOL)notes
{
    return [self findForward:forward inTextView:textView includingSelection:includingSelection quiet:quiet notes:notes skippingEmptyMatchAt:NSNotFound];
}

/// `skipped`: an empty match there is passed over (NSNotFound: none).
- (BOOL)findForward:(BOOL)forward inTextView:(NSTextView *)textView includingSelection:(BOOL)includingSelection quiet:(BOOL)quiet
              notes:(BOOL)notes skippingEmptyMatchAt:(NSUInteger)skipped
{
    TSAdvancedFindRecentSearch *search = notes ? [self.settings currentSearchReplacing:NO] : nil;
    // Next and previous always search the whole text; "in selection" applies to the actions on all matches.
    TSRegexSearch *find = [self searchForTextView:textView inSelection:NO quiet:quiet];
    if (!find)
        return NO;
    if (self.settings.startsFromTop && forward) {
        find = [[TSRegexSearch alloc] initWithString:find.string pattern:find.pattern lineEnding:find.lineEnding
                                      selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
        includingSelection = YES;
        self.settings.startsFromTop = NO;
    }
    NSArray<NSValue *> *matches = [self matchesOfFind:find inTextView:textView];
    BOOL wrapped = NO;
    NSRange found = [find rangeToSelectAmongMatches:matches forward:forward acceptsSelection:includingSelection wrapAround:self.settings.wraps didWrap:&wrapped];
    if (skipped != NSNotFound && NSEqualRanges(found, NSMakeRange(skipped, 0))) {
        // On from a caret there, which is passed over itself; a longer match that starts there is not.
        TSRegexSearch *after = [[TSRegexSearch alloc] initWithString:find.string pattern:find.pattern lineEnding:find.lineEnding
                                                      selectedRanges:@[[NSValue valueWithRange:found]] inSelection:NO error:NULL];
        found = [after rangeToSelectAmongMatches:matches forward:forward acceptsSelection:NO wrapAround:self.settings.wraps didWrap:&wrapped];
        if (NSEqualRanges(found, NSMakeRange(skipped, 0)))
            found = NSMakeRange(NSNotFound, 0);
    }
    [self.settings noteSearch:search];
    if (found.location == NSNotFound) {
        if (!quiet)
            self.beepHandler();
        [self report:TSLocalized(@"AdvancedFind.NotFound", @"Not found") isError:NO];
        return NO;
    }
    textView.selectedRange = found;
    [textView scrollRangeToVisible:found];
    [textView showFindIndicatorForRange:found];
    [self reportPosition:found inMatches:matches wrapped:wrapped];
    return YES;
}

/// The key of the matches of `find` in the text storage's cache.
static NSString *TSMatchCacheKey(TSRegexSearch *find)
{
    return [NSString stringWithFormat:@"%lu\x1f%@\x1f%@", (unsigned long)find.pattern.options, find.lineEnding ?: @"", find.pattern.findString];
}

/// The matches of a search of the whole text for `find` when they are kept, from an earlier search; else nil.
- (nullable NSArray<NSValue *> *)keptMatchesOfFind:(TSRegexSearch *)find inTextView:(NSTextView *)textView
{
    NSTextStorage *storage = textView.textStorage;
    if (find.isInSelection || !storage)
        return nil;
    return [[TSAdvancedFindMatchCache cacheForTextStorage:storage] matchesForKey:TSMatchCacheKey(find)];
}

/// The matches of `find`. A search of the whole text is kept in the text storage's cache, until the characters change.
- (NSArray<NSValue *> *)matchesOfFind:(TSRegexSearch *)find inTextView:(NSTextView *)textView
{
    NSTextStorage *storage = textView.textStorage;
    if (find.isInSelection || !storage)
        return [find findAllWithCancellation:nil] ?: @[];
    TSAdvancedFindMatchCache *cache = [TSAdvancedFindMatchCache cacheForTextStorage:storage];
    NSString *key = TSMatchCacheKey(find);
    NSArray<NSValue *> *matches = [cache matchesForKey:key];
    if (!matches) {
        matches = [find findAllWithCancellation:nil] ?: @[];
        [cache setMatches:matches forKey:key];
    }
    return matches;
}

#pragma mark Tasks

- (void)runTaskNamed:(NSString *)title inTextView:(NSTextView *)textView
                work:(id _Nullable (^)(TSAdvancedFindTask *task))work
          completion:(void (^)(id _Nullable result))completion
{
    [self runTaskNamed:title inTextView:textView work:work followsEdits:NO completion:^(id _Nullable result, NSArray<TSAdvancedFindTextEdit *> *edits) {
        completion(result);
    }];
}

- (void)runTaskNamed:(NSString *)title inTextView:(NSTextView *)textView
  followingEditsWork:(id _Nullable (^)(TSAdvancedFindTask *task))work
          completion:(void (^)(id _Nullable result, NSArray<TSAdvancedFindTextEdit *> *edits))completion
{
    [self runTaskNamed:title inTextView:textView work:work followsEdits:YES completion:completion];
}

- (void)runTaskNamed:(NSString *)title inTextView:(NSTextView *)textView
                work:(id _Nullable (^)(TSAdvancedFindTask *task))work
        followsEdits:(BOOL)followsEdits
          completion:(void (^)(id _Nullable result, NSArray<TSAdvancedFindTextEdit *> *edits))completion
{
    TSAdvancedFindTask *task = [[TSAdvancedFindTask alloc] initWithTitle:title textView:textView];
    task.sheetDelay = self.sheetDelay;
    self.runningTask = task;
    NSTextStorage *storage = textView.textStorage;
    NSUInteger version = storage ? [TSAdvancedFindMatchCache cacheForTextStorage:storage].version : 0;
    [task runWork:work completion:^(id _Nullable result, BOOL cancelled) {
        self.runningTask = nil;
        NSArray<TSAdvancedFindTextEdit *> *edits = task.editsMeanwhile;
        if (cancelled) {
            [self report:TSLocalized(@"AdvancedFind.Cancelled", @"Cancelled") isError:NO];
            completion(nil, edits);
        } else if (textView.textStorage != storage) {
            completion(nil, edits); // the text view shows another text now
        } else if (!followsEdits && storage && [TSAdvancedFindMatchCache cacheForTextStorage:storage].version != version) {
            // The text views were read-only, but something else changed the text: the result no longer fits it.
            self.beepHandler();
            [self report:TSLocalized(@"AdvancedFind.TextChanged", @"The text changed meanwhile; nothing was changed.") isError:YES];
            completion(nil, edits);
        } else {
            completion(result, edits);
        }
    }];
}

#pragma mark Replacing

- (BOOL)applyReplacements:(NSArray<TSRegexFindReplacement *> *)replacements
               toTextView:(NSTextView *)textView
           selectedRanges:(nullable NSArray<NSValue *> *)selectedRanges
               actionName:(NSString *)actionName
{
    if (replacements.count == 0)
        return NO;
    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    NSMutableArray<NSString *> *strings = [NSMutableArray array];
    for (TSRegexFindReplacement *replacement in replacements) {
        [ranges addObject:[NSValue valueWithRange:replacement.range]];
        [strings addObject:replacement.string];
    }
    // A replacement is its own undo step, never merged into the typing around it.
    [textView breakUndoCoalescing];
    if (![textView shouldChangeTextInRanges:ranges replacementStrings:strings])
        return NO;
    NSTextStorage *storage = textView.textStorage;
    [storage beginEditing];
    for (TSRegexFindReplacement *replacement in replacements.reverseObjectEnumerator)
        [storage replaceCharactersInRange:replacement.range withString:replacement.string];
    [storage endEditing];
    [textView didChangeText];
    [textView.undoManager setActionName:actionName];
    if (selectedRanges != nil && selectedRanges.count > 0) {
        NSArray<NSValue *> *ranges = selectedRanges;
        textView.selectedRanges = ranges;
    }
    return YES;
}

- (BOOL)replaceInTextView:(NSTextView *)textView
{
    return [self replaceInTextView:textView quietly:NO];
}

/// Replaces the selection when it is a match. `quietly`: no beep and no message when it is not, or when the find
/// string is invalid (Replace & Find goes on to find).
- (BOOL)replaceInTextView:(NSTextView *)textView quietly:(BOOL)quietly
{
    return [self replaceInTextView:textView quietly:quietly emptyMatchNowAt:NULL];
}

/// `emptyMatch`: when the match replaced was empty, where it is after the replacement, at the end of the new text.
- (BOOL)replaceInTextView:(NSTextView *)textView quietly:(BOOL)quietly emptyMatchNowAt:(nullable NSUInteger *)emptyMatch
{
    TSAdvancedFindRecentSearch *search = [self.settings currentSearchReplacing:YES];
    TSRegexSearch *find = [self searchForTextView:textView inSelection:NO quiet:quietly];
    if (!find)
        return NO;
    TSRegexReplacementTemplate *template = [[TSRegexReplacementTemplate alloc] initWithString:self.settings.replaceString pattern:find.pattern syntax:self.settings.replacementSyntax];
    // The matches of the whole text as Find Next left them; searched afresh only when the selection needs them.
    TSRegexFindReplacement *replacement = [find replacementOfSelectedMatchWithTemplate:template wholeTextMatches:^NSArray<NSValue *> *_Nullable(BOOL needed) {
        return needed ? [self matchesOfFind:find inTextView:textView] : [self keptMatchesOfFind:find inTextView:textView];
    }];
    if (!replacement) {
        if (!quietly)
            self.beepHandler();
        return NO;
    }
    NSRange selection = NSMakeRange(replacement.range.location, replacement.string.length);
    BOOL done = [self applyReplacements:@[replacement] toTextView:textView selectedRanges:@[[NSValue valueWithRange:selection]]
                             actionName:TSLocalized(@"AdvancedFind.ReplaceAction", @"Replace")];
    if (done && emptyMatch && replacement.range.length == 0)
        *emptyMatch = NSMaxRange(selection);
    if (done) {
        [self.settings noteSearch:search]; // only a replacement that was made goes into the recent searches
        [textView scrollRangeToVisible:selection];
    }
    return done;
}

- (BOOL)selectAllInTextView:(NSTextView *)textView inSelection:(BOOL)inSelection
{
    TSRegexSearch *find = [self searchForTextView:textView inSelection:inSelection quiet:NO];
    if (!find)
        return NO; // already beeped and reported
    NSArray<NSValue *> *matches = [self matchesOfFind:find inTextView:textView];
    [self.settings noteFindString];
    if (matches.count == 0) {
        self.beepHandler();
        [self report:TSLocalized(@"AdvancedFind.NotFound", @"Not found") isError:NO];
        return NO;
    }
    textView.selectedRanges = matches;
    [textView scrollRangeToVisible:matches.firstObject.rangeValue];
    NSString *format = TSLocalized(@"AdvancedFind.Found", @"%lu found");
    [self report:[NSString stringWithFormat:format, (unsigned long)matches.count] isError:NO];
    return YES;
}

#pragma mark Highlights

- (void)removeHighlightsInTextView:(NSTextView *)textView
{
    NSTextStorage *storage = textView.textStorage;
    if (storage)
        [[TSAdvancedFindHighlights existingHighlightsForTextStorage:storage] removeAll];
}

- (BOOL)highlightInTextView:(NSTextView *)textView
{
    TSRegexSearch *find = [self searchForTextView:textView inSelection:self.settings.inSelection quiet:NO];
    NSTextStorage *storage = textView.textStorage;
    if (!find || !storage)
        return NO;
    NSArray<NSValue *> *matches;
    NSUInteger groupCount = find.pattern.numberOfCaptureGroups;
    if (groupCount > 0) {
        // The groups show in their colors, as in the list of Find All. The cache keeps the matches only.
        NSData *groups = nil;
        matches = [find findAllWithGroupRanges:&groups cancellation:nil] ?: @[];
        [[TSAdvancedFindHighlights highlightsForTextStorage:storage] setRanges:matches groupRanges:groups ?: [NSData data] groupCount:groups ? groupCount : 0];
    } else {
        matches = [self matchesOfFind:find inTextView:textView];
        [TSAdvancedFindHighlights highlightsForTextStorage:storage].ranges = matches;
    }
    NSString *format = TSLocalized(@"AdvancedFind.Found", @"%lu found");
    [self report:[NSString stringWithFormat:format, (unsigned long)matches.count] isError:NO];
    if (matches.count == 0)
        self.beepHandler();
    return matches.count > 0;
}

@end
