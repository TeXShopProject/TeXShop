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

/// The key of the matches of a search for `pattern`, its find string put in `lineEnding`, in the text storage's cache.
static NSString *TSMatchKey(TSRegexFindPattern *pattern, NSString *_Nullable lineEnding)
{
    return [NSString stringWithFormat:@"%lu\x1f%@\x1f%@", (unsigned long)TSRegexFindMatchingOptions(pattern.options), lineEnding ?: @"", pattern.findString];
}

/// The same for a search of the whole text for `find`.
NSString *TSMatchCacheKey(TSRegexSearch *find)
{
    return TSMatchKey(find.pattern, find.lineEnding);
}

/// Where `range` is in `ranges`, which are in order; NSNotFound when it is not there.
static NSUInteger TSIndexOfRange(NSArray<NSValue *> *ranges, NSRange range)
{
    return [ranges indexOfObject:[NSValue valueWithRange:range] inSortedRange:NSMakeRange(0, ranges.count)
                         options:NSBinarySearchingFirstEqual usingComparator:^NSComparisonResult(NSValue *one, NSValue *other) {
        NSRange x = one.rangeValue, y = other.rangeValue;
        if (x.location != y.location)
            return x.location < y.location ? NSOrderedAscending : NSOrderedDescending;
        return x.length == y.length ? NSOrderedSame : (x.length < y.length ? NSOrderedAscending : NSOrderedDescending);
    }];
}

/// A match that a search selected in a text view (Find Next or Previous, a row of Find All): what Replace replaces
/// while the text and the search stay as they were and no other selection is made (even one back on the same range).
/// AppKit may widen the selection to whole characters; `match` is the match itself. `groups` are the match and its
/// groups as the search listed them (element 0 is the match), and `previousEnd` where OgreKit's \- starts for it.
@interface TSSelectedMatch : NSObject
@property (nonatomic, weak, nullable) NSTextView *textView;
@property (nonatomic) NSUInteger version;
@property (nonatomic) NSUInteger conditionVersion;
@property (nonatomic, copy) NSString *key;
@property (nonatomic) NSRange match;
@property (nonatomic, copy) NSArray<NSValue *> *groups;
@property (nonatomic) NSUInteger previousEnd;
@end

@implementation TSSelectedMatch
@end

/// The text that Replace put in place of a match, while it stays selected and nothing else changed (another selection
/// made since, or a match found since, drops it): Replace & Find does not replace it again, but goes on from its end
/// (an empty match replaced is found there again: it is passed).
@interface TSReplacedText : NSObject
@property (nonatomic, weak, nullable) NSTextView *textView;
@property (nonatomic) NSUInteger version;
@property (nonatomic) NSUInteger conditionVersion;
@property (nonatomic, copy) NSString *key;
@property (nonatomic) NSRange inserted;
@property (nonatomic) BOOL replacedEmptyMatch;
@end

@implementation TSReplacedText
@end

@interface TSAdvancedFindController ()
@property (nonatomic, nullable) TSSelectedMatch *selectedMatch;
@property (nonatomic, nullable) TSReplacedText *replacedText;
@end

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
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(textViewDidChangeSelection:)
                                                   name:NSTextViewDidChangeSelectionNotification object:nil];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/// Any selection made in the text view after a search selected a match or Replace its text (by hand, a drag that
/// ends where it started, or any action): the match or the text kept for Replace is not the selection any more.
/// The panel keeps them only after making its own selection, so its own changes come before.
- (void)textViewDidChangeSelection:(NSNotification *)notification
{
    NSTextView *textView = notification.object;
    if (self.selectedMatch.textView == textView)
        self.selectedMatch = nil;
    if (self.replacedText.textView == textView)
        self.replacedText = nil;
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
                // The text put in place of the match is not replaced again when the search after it found nothing:
                // a second press goes on from its end, as the first did.
                TSReplacedText *_Nullable done = [self replacedTextInTextView:textView];
                BOOL replaced = !done && [self replaceInTextView:textView quietly:YES];
                if (replaced)
                    done = self.replacedText;
                if (!replaced && !done && ![self searchForTextView:textView inSelection:NO quiet:YES])
                    return [self searchForTextView:textView inSelection:NO quiet:NO] != nil;
                return [self findForward:YES inTextView:textView includingSelection:NO quiet:NO notes:!replaced after:done];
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
    return [self findForward:forward inTextView:textView includingSelection:includingSelection quiet:quiet notes:notes after:nil];
}

/// `replaced`: the text that Replace put in place of a match; the search goes on from its end, and passes an empty
/// match there when the match replaced was empty (it is found again after the text put in its place).
- (BOOL)findForward:(BOOL)forward inTextView:(NSTextView *)textView includingSelection:(BOOL)includingSelection quiet:(BOOL)quiet
              notes:(BOOL)notes after:(nullable TSReplacedText *)replaced
{
    NSUInteger skipped = replaced.replacedEmptyMatch ? NSMaxRange(replaced.inserted) : NSNotFound;
    TSAdvancedFindRecentSearch *search = notes ? [self.settings currentSearchReplacing:NO] : nil;
    // Next and previous always search the whole text; "in selection" applies to the actions on all matches.
    TSRegexSearch *find = [self searchForTextView:textView inSelection:NO quiet:quiet];
    if (!find)
        return NO;
    // The search goes on from the match or the text that the panel selected itself, not from the selection AppKit
    // made of it, which may take in whole characters.
    // After Replace, the matches from the end of the text put in are taken, also one that starts there.
    TSSelectedMatch *_Nullable selected = replaced ? nil : [self selectedMatchForFind:find inTextView:textView];
    NSRange from = replaced ? NSMakeRange(NSMaxRange(replaced.inserted), 0) : selected ? selected.match : NSMakeRange(NSNotFound, 0);
    if (replaced)
        includingSelection = YES;
    if (self.settings.startsFromTop && forward) {
        from = NSMakeRange(0, 0);
        includingSelection = YES;
        self.settings.startsFromTop = NO;
    }
    if (from.location != NSNotFound)
        find = [[TSRegexSearch alloc] initWithString:find.string pattern:find.pattern lineEnding:find.lineEnding
                                      selectedRanges:@[[NSValue valueWithRange:from]] inSelection:NO error:NULL];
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
    self.replacedText = nil; // the match found is replaced by the next press, not passed as the text put in
    textView.selectedRange = found;
    [self noteMatch:found among:matches ofFind:find inTextView:textView];
    [textView scrollRangeToVisible:found];
    [textView showFindIndicatorForRange:found];
    [self reportPosition:found inMatches:matches wrapped:wrapped];
    return YES;
}

/// The version of the characters of the text view's text, counted up by each edit.
- (NSUInteger)versionOfTextView:(NSTextView *)textView
{
    NSTextStorage *storage = textView.textStorage;
    return storage ? [TSAdvancedFindMatchCache cacheForTextStorage:storage].version : NSNotFound;
}

/// Keeps `match`, just selected in the text view, for Replace, with the groups the search of the whole text found;
/// nothing when it is not one of `matches`.
- (void)noteMatch:(NSRange)match among:(NSArray<NSValue *> *)matches ofFind:(TSRegexSearch *)find inTextView:(NSTextView *)textView
{
    self.selectedMatch = nil;
    NSUInteger index = TSIndexOfRange(matches, match);
    if (index == NSNotFound || find.isInSelection)
        return;
    NSArray<NSValue *> *groups = [self groupsOfMatchAtIndex:index of:matches ofFind:find inTextView:textView];
    if (!groups)
        return;
    [self keepMatch:(NSArray<NSValue *> *)groups previousEnd:index > 0 ? NSMaxRange(matches[index - 1].rangeValue) : 0
             ofFind:find inTextView:textView];
}

- (void)keepMatch:(NSArray<NSValue *> *)groups previousEnd:(NSUInteger)previousEnd ofFind:(TSRegexSearch *)find inTextView:(NSTextView *)textView
{
    TSSelectedMatch *selected = [TSSelectedMatch new];
    selected.textView = textView;
    selected.version = [self versionOfTextView:textView];
    selected.conditionVersion = self.settings.conditionVersion;
    selected.key = TSMatchCacheKey(find);
    selected.match = groups.firstObject.rangeValue;
    selected.groups = groups;
    selected.previousEnd = previousEnd;
    self.selectedMatch = selected;
}

- (void)noteItem:(TSAdvancedFindResultItem *)item ofResults:(TSAdvancedFindResults *)results inTextView:(NSTextView *)textView
{
    self.selectedMatch = nil;
    self.replacedText = nil;
    // Only a row of a list made of the text as it is, by the search the panel holds now: the groups it was listed
    // with are those of the match. Any other row is a selection as one made by hand.
    NSUInteger index = [results.items indexOfObjectIdenticalTo:item];
    TSRegexSearch *find = [self searchForTextView:textView inSelection:NO quiet:YES];
    NSRange match = item.foundRanges.firstObject.rangeValue;
    if (index == NSNotFound || item.isStale || results.editedSinceSearch || results.textStorage != textView.textStorage
        || !find || ![TSMatchKey(results.pattern, results.lineEnding) isEqualToString:TSMatchCacheKey(find)]
        || !NSEqualRanges(match, item.currentRange))
        return;
    // OgreKit's \- from the end of the row before, as in Replace All; in a selection, not before the start of the
    // range searched that holds the match.
    NSUInteger previousEnd = index > 0 ? NSMaxRange(results.items[index - 1].foundRanges.firstObject.rangeValue) : 0;
    for (NSValue *value in results.scopeRanges ?: @[]) {
        NSRange scope = value.rangeValue;
        if (match.location >= scope.location && NSMaxRange(match) <= NSMaxRange(scope)) {
            previousEnd = MAX(previousEnd, scope.location);
            break;
        }
    }
    [self keepMatch:item.foundRanges previousEnd:previousEnd ofFind:find inTextView:textView];
}

/// The match kept for Replace, while the text view shows it selected and neither the text nor the search changed.
/// (A selection made since has dropped it.)
- (nullable TSSelectedMatch *)selectedMatchForFind:(TSRegexSearch *)find inTextView:(NSTextView *)textView
{
    TSSelectedMatch *_Nullable selected = self.selectedMatch;
    if (!selected || selected.textView != textView || selected.version != [self versionOfTextView:textView]
        || selected.conditionVersion != self.settings.conditionVersion || ![selected.key isEqualToString:TSMatchCacheKey(find)])
        return nil;
    return selected;
}

/// The text that Replace put in the text view, while it stays selected and neither the text nor the search changed.
- (nullable TSReplacedText *)replacedTextInTextView:(NSTextView *)textView
{
    TSReplacedText *_Nullable done = self.replacedText;
    TSRegexSearch *_Nullable find = done ? [self searchForTextView:textView inSelection:NO quiet:YES] : nil;
    if (!done || !find || done.textView != textView || done.version != [self versionOfTextView:textView]
        || done.conditionVersion != self.settings.conditionVersion || ![done.key isEqualToString:TSMatchCacheKey(find)])
        return nil;
    return done;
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
        NSData *groups = nil;
        matches = [find findAllWithGroupRanges:&groups cancellation:nil] ?: @[];
        [cache setMatches:matches groupRanges:groups forKey:key];
    }
    return matches;
}

/// `matches[index]`, the matches of the whole text that -matchesOfFind:inTextView: gave, with its groups as the search
/// found them (element 0 is the match), from the cache; they are searched again when the cache has none for them.
- (nullable NSArray<NSValue *> *)groupsOfMatchAtIndex:(NSUInteger)index of:(NSArray<NSValue *> *)matches
                                               ofFind:(TSRegexSearch *)find inTextView:(NSTextView *)textView
{
    NSTextStorage *storage = textView.textStorage;
    if (!storage)
        return nil;
    TSAdvancedFindMatchCache *cache = [TSAdvancedFindMatchCache cacheForTextStorage:storage];
    NSString *key = TSMatchCacheKey(find);
    NSArray<NSValue *> *all = matches;
    NSData *_Nullable groups = [cache groupRangesForKey:key];
    if (!groups) {
        NSData *found = nil;
        NSArray<NSValue *> *_Nullable again = [find findAllWithGroupRanges:&found cancellation:nil];
        if (!again || !found || ![again isEqualToArray:matches])
            return nil;
        groups = found;
        [cache setMatches:(NSArray<NSValue *> *)again groupRanges:groups forKey:key];
    }
    NSData *ranges = (NSData *)groups;
    NSUInteger groupCount = find.pattern.numberOfCaptureGroups;
    if (index >= all.count || ranges.length < all.count * groupCount * sizeof(NSRange))
        return nil;
    NSMutableArray<NSValue *> *result = [NSMutableArray arrayWithObject:all[index]];
    const NSRange *group = (const NSRange *)ranges.bytes + index * groupCount;
    for (NSUInteger k = 0; k < groupCount; k++)
        [result addObject:[NSValue valueWithRange:group[k]]];
    return result;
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

/// Replaces the match that a search selected, or the first match inside a selection made by hand. `quietly`: no beep
/// and no message when there is none, or when the find string is invalid (Replace & Find goes on to find).
- (BOOL)replaceInTextView:(NSTextView *)textView quietly:(BOOL)quietly
{
    TSAdvancedFindRecentSearch *search = [self.settings currentSearchReplacing:YES];
    TSRegexSearch *find = [self searchForTextView:textView inSelection:NO quiet:quietly];
    if (!find)
        return NO;
    TSRegexReplacementTemplate *template = [[TSRegexReplacementTemplate alloc] initWithString:self.settings.replaceString pattern:find.pattern syntax:self.settings.replacementSyntax];
    TSSelectedMatch *_Nullable selected = [self selectedMatchForFind:find inTextView:textView];
    TSRegexFindReplacement *_Nullable replacement = selected ? [find replacementOfMatchWithRanges:selected.groups previousMatchEnd:selected.previousEnd withTemplate:template]
                                                             : [find replacementInSelectionWithTemplate:template];
    if (!replacement) {
        if (!quietly)
            self.beepHandler();
        return NO;
    }
    NSRange selection = NSMakeRange(replacement.range.location, replacement.string.length);
    BOOL done = [self applyReplacements:@[replacement] toTextView:textView selectedRanges:@[[NSValue valueWithRange:selection]]
                             actionName:TSLocalized(@"AdvancedFind.ReplaceAction", @"Replace")];
    if (done) {
        self.selectedMatch = nil;
        TSReplacedText *replaced = [TSReplacedText new];
        replaced.textView = textView;
        replaced.version = [self versionOfTextView:textView];
        replaced.conditionVersion = self.settings.conditionVersion;
        replaced.key = TSMatchCacheKey(find);
        replaced.inserted = selection;
        replaced.replacedEmptyMatch = replacement.range.length == 0;
        self.replacedText = replaced;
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
