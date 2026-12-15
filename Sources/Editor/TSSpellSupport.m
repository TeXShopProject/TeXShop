/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2026 Ralph Martin and Yusuke Terada
 * SPDX-License-Identifier: GPL-2.0-or-later
 * TeX-aware spelling implementation by Ralph Martin.
 *
 * See TSSpellSupport.h.
 *
 * This file is part of the TeX-aware spell checking added to TeXShop. It is
 * distributed under the same GNU General Public License as TeXShop.
 */

#import "TSSpellSupport.h"
#import "TSSpellExclusions.h"
#import "TSOwnTextFileOpening.h"
#import <objc/runtime.h>


// Data for the list of learned words in the "Forget Learned Words" sheet.
@interface TSLearnedWordsList : NSObject <NSTableViewDataSource>
@property (nonatomic, copy) NSArray<NSString *> *words;
@end
@implementation TSLearnedWordsList
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return (NSInteger)[self.words count]; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return self.words[(NSUInteger)row];
}
@end

// Ancient Greek. The system's Greek dictionary is for modern, monotonic Greek
// and has no ancient words; no dictionary for Ancient Greek comes with the
// system. Greek written with the marks of the polytonic system only, such as
// breathings, the circumflex, the grave accent or the iota subscript (ἀσκόν, τὸν,
// ἀρχῇ), is Ancient Greek, and a paragraph of Greek text that has a letter with
// one of them is not checked.

static BOOL IsGreekLanguage(NSString *_Nullable language)
{
    NSString *code = [language stringByReplacingOccurrencesOfString:@"-" withString:@"_"] ?: @"";
    return [code caseInsensitiveCompare:@"el"] == NSOrderedSame || [code.lowercaseString hasPrefix:@"el_"];
}

// YES if `range` of `s` has a letter with a mark of polytonic Greek. The text is
// looked at decomposed, so that a letter of the Greek Extended block that is the
// same as a monotonic one (ί with oxia is ί with tonos) does not count.
static BOOL RangeHasPolytonicGreek(NSString *s, NSRange range)
{
    NSString *decomposed = [[s substringWithRange:range] decomposedStringWithCanonicalMapping];
    NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
    unichar previous = 0;
    for (NSUInteger i = 0; i < decomposed.length; i++) {
        unichar c = [decomposed characterAtIndex:i];
        switch (c) {
            case 0x037A:                                // spacing ypogegrammeni
            case 0x1FBD: case 0x1FBF: case 0x1FC0: case 0x1FFE:   // spacing koronis, psili, perispomeni, dasia
                return YES;
            case 0x0313: case 0x0314: case 0x0343:      // breathings, koronis,
            case 0x0342: case 0x0345:                   // perispomeni, ypogegrammeni
            case 0x0300:                                // and the grave accent, on a Greek letter
                if (previous >= 0x0370 && previous <= 0x03FF && [letters characterIsMember:previous]) return YES;
                break;
        }
        if (c < 0x0300 || c > 0x036F) previous = c;
    }
    return NO;
}

// YES if the line `line` of the masked text is blank in the original text, as
// a line that ends a paragraph is: a line left blank only by what the rules
// exclude, such as a comment, does not end one.
static BOOL LineIsBlank(TSSpellMask *mask, NSRange line)
{
    NSCharacterSet *text = NSCharacterSet.whitespaceAndNewlineCharacterSet.invertedSet;
    if ([mask.masked rangeOfCharacterFromSet:text options:NSLiteralSearch range:line].location != NSNotFound) return NO;
    NSString *original = mask.original;
    NSRange source = NSIntersectionRange([mask originalRangeForMaskedRange:line], NSMakeRange(0, original.length));
    return [original rangeOfCharacterFromSet:text options:NSLiteralSearch range:source].location == NSNotFound;
}

// The paragraphs of the masked text, in order and covering all of it: each is
// the lines between blank lines, or a run of blank lines. Found in one pass.
static NSArray<NSValue *> *Paragraphs(TSSpellMask *mask)
{
    NSString *s = mask.masked;
    NSMutableArray<NSValue *> *paragraphs = [NSMutableArray array];
    NSUInteger start = 0, index = 0;
    BOOL blank = NO;
    while (index < s.length) {
        NSUInteger lineEnd;
        [s getLineStart:NULL end:&lineEnd contentsEnd:NULL forRange:NSMakeRange(index, 0)];
        BOOL lineBlank = LineIsBlank(mask, NSMakeRange(index, lineEnd - index));
        if (index > start && lineBlank != blank) {
            [paragraphs addObject:[NSValue valueWithRange:NSMakeRange(start, index - start)]];
            start = index;
        }
        blank = lineBlank;
        index = lineEnd;
    }
    if (s.length > start) [paragraphs addObject:[NSValue valueWithRange:NSMakeRange(start, s.length - start)]];
    return paragraphs;
}

// A piece of the masked text that has words and is checked in one language:
// `language` is the checker's language, nil for the document's; `checked` is NO
// for a piece that is not checked at all, `ancientGreek` YES for a paragraph of
// Ancient Greek.
@interface TSSpellPiece : NSObject
@property (nonatomic) NSRange range;
@property (nonatomic, copy, nullable) NSString *language;
@property (nonatomic) BOOL checked;
@property (nonatomic) BOOL ancientGreek;
@end
@implementation TSSpellPiece
@end

static char TSSpellPiecesKey;

@implementation TSSpellSupport

#pragma mark - Find Next

// Scroll so the line containing `range` is vertically centred in the visible
// area, as far as the ends of the document allow.
//
// A long text is laid out only where it is needed (non-contiguous layout), and
// where text that has not been laid out lies is an estimate. Laid out alone,
// the range is placed among estimates. Once the lines to be shown above it are
// laid out, it moves, often by more than a screen, while the view keeps its
// top line, so that it could end up below the visible area (#38). So the text
// that is to be shown around the range is laid out first, until the range
// stays where it is, and the view is then scrolled once. About a screen of
// text is laid out, not the whole text before the range. This also lays out
// the text below the range, so that the text view is already tall enough to
// centre it when the text is laid out in full.
+ (void)centerRange:(NSRange)range inTextView:(NSTextView *)tv
{
    NSScrollView *sv = tv.enclosingScrollView;
    if (!sv) { [tv scrollRangeToVisible:range]; return; }
    NSLayoutManager *lm = tv.layoutManager;
    NSTextContainer *tc = tv.textContainer;
    NSClipView *clip = sv.contentView;
    CGFloat viewH = clip.bounds.size.height;
    NSRect r = NSZeroRect;
    for (NSUInteger pass = 0; pass < 8; pass++) {
        [lm ensureLayoutForCharacterRange:range];
        NSRange glyphs = [lm glyphRangeForCharacterRange:range actualCharacterRange:NULL];
        NSRect placed = [lm boundingRectForGlyphRange:glyphs inTextContainer:tc];
        if (pass > 0 && NSEqualRects(placed, r)) break;
        r = placed;
        // The part of the text container that is to be visible.
        [lm ensureLayoutForBoundingRect:NSMakeRect(0, NSMidY(r) - viewH / 2, tc.size.width, viewH)
                        inTextContainer:tc];
    }
    CGFloat midY = NSMidY(r) + tv.textContainerOrigin.y;
    CGFloat docH = MAX(tv.frame.size.height, NSMaxY(r) + 2 * tv.textContainerOrigin.y);
    CGFloat topY = midY - viewH / 2;
    topY = MAX(0, MIN(topY, MAX(docH - viewH, 0)));
    [clip scrollToPoint:NSMakePoint(clip.bounds.origin.x, topY)];
    [sv reflectScrolledClipView:clip];
}

// The system spell checker's language for a language code from the rules file
// (for example "de", or "pt_BR"), as NSSpellChecker names its languages, nil if
// it has none. *isDocument is set to YES if the code is the language the document
// is being checked in, so that no special treatment is needed.
+ (NSString *)checkerLanguageForCode:(NSString *)code isDocumentLanguage:(BOOL *)isDocument
{
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSString *document = [[checker language] stringByReplacingOccurrencesOfString:@"-" withString:@"_"] ?: @"";
    NSString *wanted = [code stringByReplacingOccurrencesOfString:@"-" withString:@"_"];

    static NSMutableDictionary<NSString *, NSArray *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%@|%@", wanted, document];
    NSArray *known = cache[key];
    if (!known) {
        BOOL hasRegion = [wanted rangeOfString:@"_"].location != NSNotFound;
        BOOL same = hasRegion ? [document isEqualToString:wanted]
                              : ([document isEqualToString:wanted] || [document hasPrefix:[wanted stringByAppendingString:@"_"]]);
        NSString *found = nil;
        if (!same) {
            NSString *base = hasRegion ? [wanted substringToIndex:[wanted rangeOfString:@"_"].location] : wanted;
            NSString *prefixed = nil;
            for (NSString *available in [checker availableLanguages]) {
                NSString *a = [available stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
                if ([a isEqualToString:wanted]) { found = available; break; }
                if (!found && hasRegion && [a isEqualToString:base]) found = available;
                if (!prefixed && [a hasPrefix:[base stringByAppendingString:@"_"]]) prefixed = available;
            }
            if (!found) found = prefixed;
        }
        // The language found, if any, follows the answer whether it is the document's language.
        known = found ? @[@(same), found] : @[@(same)];
        cache[key] = known;
    }
    *isDocument = [known[0] boolValue];
    return known.count > 1 ? known[1] : nil;
}

// The pieces of the masked text: the language segments (or the whole text),
// those checked in Greek cut into paragraphs, so that a paragraph of Ancient
// Greek is left out on its own. Pieces without a letter or digit (blanks, and
// the braces left between language commands) have no words to check and are
// left out. Kept with the mask, for each language the document is checked in.
+ (NSArray<TSSpellPiece *> *)piecesForMask:(TSSpellMask *)mask
{
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSString *document = checker.language ?: @"";
    NSMutableDictionary<NSString *, NSArray<TSSpellPiece *> *> *cache = objc_getAssociatedObject(mask, &TSSpellPiecesKey);
    if (!cache) {
        cache = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(mask, &TSSpellPiecesKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSArray<TSSpellPiece *> *known = cache[document];
    if (known) return known;

    NSString *masked = mask.masked;
    BOOL greekDocument = IsGreekLanguage(document);
    NSCharacterSet *wordCharacters = [NSCharacterSet alphanumericCharacterSet];
    NSMutableArray<TSSpellPiece *> *pieces = [NSMutableArray array];
    __block NSArray<NSValue *> *paragraphs = nil;                 // found when first needed
    void (^add)(NSRange, NSString *, BOOL, BOOL) = ^(NSRange range, NSString *language, BOOL checked, BOOL greek) {
        if ([masked rangeOfCharacterFromSet:wordCharacters options:NSLiteralSearch range:range].location == NSNotFound) return;
        if (!checked || !greek) {
            TSSpellPiece *piece = [TSSpellPiece new];
            piece.range = range; piece.language = language; piece.checked = checked;
            [pieces addObject:piece];
            return;
        }
        if (!paragraphs) paragraphs = Paragraphs(mask);
        NSUInteger lo = 0, hi = paragraphs.count;        // the first paragraph that ends after the range starts
        while (lo < hi) {
            NSUInteger mid = lo + (hi - lo) / 2;
            if (NSMaxRange(paragraphs[mid].rangeValue) <= range.location) lo = mid + 1; else hi = mid;
        }
        for (NSUInteger k = lo; k < paragraphs.count && paragraphs[k].rangeValue.location < NSMaxRange(range); k++) {
            NSRange paragraph = NSIntersectionRange(paragraphs[k].rangeValue, range);
            if ([masked rangeOfCharacterFromSet:wordCharacters options:NSLiteralSearch range:paragraph].location == NSNotFound) continue;
            TSSpellPiece *piece = [TSSpellPiece new];
            piece.range = paragraph; piece.language = language;
            piece.ancientGreek = RangeHasPolytonicGreek(masked, paragraph);
            piece.checked = !piece.ancientGreek;
            [pieces addObject:piece];
        }
    };
    NSArray<TSSpellLanguageSegment *> *segments = [mask languageSegments];
    if (!segments) add(NSMakeRange(0, masked.length), nil, YES, greekDocument);
    // Segments next to each other that are checked in the same language are one
    // stretch, so that a paragraph of Ancient Greek is found across them (Greek
    // in a Greek document marked as Greek). A segment without words (a blank or
    // the braces between two language commands) joins the stretch before it, and
    // the stretch after it when it is the first.
    NSRange stretch = NSMakeRange(NSNotFound, 0);
    NSString *stretchLanguage = nil;
    BOOL stretchChecked = NO, stretchWordless = NO;
    for (NSUInteger k = 0; k <= segments.count; k++) {
        TSSpellLanguageSegment *segment = k < segments.count ? segments[k] : nil;
        BOOL isDocument = YES;
        NSString *language = segment.language ? [self checkerLanguageForCode:segment.language isDocumentLanguage:&isDocument] : nil;
        if (isDocument) language = nil;
        BOOL checked = isDocument || language != nil;       // nil: no checker for this language
        BOOL wordless = segment && [masked rangeOfCharacterFromSet:wordCharacters options:NSLiteralSearch range:segment.range].location == NSNotFound;
        if (segment && stretch.location != NSNotFound && (wordless || stretchWordless || (checked == stretchChecked
            && (language == stretchLanguage || [language isEqualToString:stretchLanguage])))) {
            stretch.length = NSMaxRange(segment.range) - stretch.location;
            if (stretchWordless && !wordless) { stretchLanguage = language; stretchChecked = checked; stretchWordless = NO; }
            continue;
        }
        if (stretch.location != NSNotFound)
            add(stretch, stretchLanguage, stretchChecked, stretchLanguage ? IsGreekLanguage(stretchLanguage) : greekDocument);
        if (!segment) break;
        stretch = segment.range; stretchLanguage = language; stretchChecked = checked; stretchWordless = wordless;
    }
    cache[document] = pieces;
    return pieces;
}

// The first misspelling at or after `from` in the masked text. Text marked as
// being in another language is checked in that language (and not at all if the
// system has no spell checker for it); the rest in the document's language.
// Paragraphs of Ancient Greek are not checked.
+ (NSRange)misspellingInMask:(TSSpellMask *)mask from:(NSUInteger)from tag:(NSInteger)tag
{
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSString *masked = mask.masked;
    if (from >= masked.length) return NSMakeRange(NSNotFound, 0);
    if (![mask languageSegments] && !IsGreekLanguage(checker.language))
        return [checker checkSpellingOfString:masked startingAt:(NSInteger)from language:nil wrap:NO
                       inSpellDocumentWithTag:tag wordCount:NULL];

    // The checker is called once for each run of pieces that are checked in
    // the same language; the runs on either side of a piece left out can join.
    NSArray<TSSpellPiece *> *pieces = [self piecesForMask:mask];
    NSRange run = NSMakeRange(NSNotFound, 0);
    NSString *runLanguage = nil;
    for (NSUInteger k = 0; k <= pieces.count; k++) {
        TSSpellPiece *piece = (k < pieces.count) ? pieces[k] : nil;
        if (piece && NSMaxRange(piece.range) <= from) continue;
        NSString *language = piece.language;
        BOOL checked = piece ? piece.checked : YES;
        if (piece && checked && run.location != NSNotFound && (language == runLanguage || [language isEqualToString:runLanguage])) {
            run.length = NSMaxRange(piece.range) - run.location;
            continue;
        }
        if (run.location != NSNotFound) {
            NSString *text = [masked substringWithRange:run];
            NSUInteger offset = from > run.location ? from - run.location : 0;
            NSRange bad = [checker checkSpellingOfString:text startingAt:(NSInteger)offset language:runLanguage wrap:NO
                                  inSpellDocumentWithTag:tag wordCount:NULL];
            if (bad.location != NSNotFound && bad.length > 0)
                return NSMakeRange(bad.location + run.location, bad.length);
        }
        run = (piece && checked) ? piece.range : NSMakeRange(NSNotFound, 0);
        runLanguage = language;
    }
    return NSMakeRange(NSNotFound, 0);
}

// YES if the text at `range` in the original text is in a language other than
// the document's, so that the system's check (in the document's language) is not
// to be trusted for it.
+ (BOOL)rangeIsInOtherLanguage:(NSRange)range mask:(TSSpellMask *)mask
{
    if (!mask.hasLanguages) return NO;
    NSString *code = [mask languageForOriginalIndex:range.location];
    if (!code) return NO;
    BOOL isDocument;
    [self checkerLanguageForCode:code isDocumentLanguage:&isDocument];
    return !isDocument;
}

// YES if the text at `range` in the original text is in a paragraph of Ancient
// Greek that the document's language, Greek, would check.
+ (BOOL)rangeIsInAncientGreek:(NSRange)range mask:(TSSpellMask *)mask
{
    if (!IsGreekLanguage([NSSpellChecker sharedSpellChecker].language)) return NO;
    NSUInteger index = [mask maskedIndexForOriginalIndex:range.location];
    NSArray<TSSpellPiece *> *pieces = [self piecesForMask:mask];
    NSUInteger lo = 0, hi = pieces.count;        // the first piece that ends after index
    while (lo < hi) {
        NSUInteger mid = lo + (hi - lo) / 2;
        if (NSMaxRange(pieces[mid].range) <= index) lo = mid + 1; else hi = mid;
    }
    return lo < pieces.count && NSLocationInRange(index, pieces[lo].range) && pieces[lo].ancientGreek;
}

+ (BOOL)mask:(TSSpellMask *)mask excludesSpellingInRange:(NSRange)range
{
    if ([mask rangeTouchesExclusion:range] || [mask rangeIsNextToAccent:range]) return YES;
    // Text in another language than the document's (\foreignlanguage, ...) is
    // checked by the review, in its own language, but not marked while typing.
    if ([self rangeIsInOtherLanguage:range mask:mask]) return YES;
    return [self rangeIsInAncientGreek:range mask:mask];
}

#pragma mark - Change All

// The text view and the (masked) word last offered to the Spelling and Grammar
// panel, which "Change All" works on.
static __weak NSTextView *sReviewView;
static NSString *sReviewWord;

// Bind replacement to the document and snapshot reviewed.
static NSString *sReviewText;
static NSRange sReviewSelection;
static NSTextField *sReplacementField;
static NSTextField *sReplacementStatus;
static __weak NSButton *sChangeAllButton;
static NSPopover *sStatusPopover;
static BOOL sUpdatingSpellingPanel;
static __weak NSEvent *sPanelUpdateEvent;

static NSView *TSChangeAllStatusView(NSTextField *status);

// Say what Change All reports in a popover from its button, or close the
// popover when `message` is empty. The row below the panel keeps no room for
// these messages, which only come with a beep when Change All is refused.
static void ShowChangeAllStatus(NSString *message)
{
    sReplacementStatus.stringValue = message;
    if (message.length == 0) {
        [sStatusPopover close];
        return;
    }
    NSButton *button = sChangeAllButton;
    if (!sReplacementStatus || !button.window.isVisible) return;
    NSView *view = TSChangeAllStatusView(sReplacementStatus);
    if (!sStatusPopover) {
        sStatusPopover = [[NSPopover alloc] init];
        sStatusPopover.behavior = NSPopoverBehaviorTransient;
        sStatusPopover.contentViewController = [[NSViewController alloc] init];
    }
    sStatusPopover.contentViewController.view = view;
    sStatusPopover.contentSize = view.frame.size;
    [sStatusPopover showRelativeToRect:button.bounds ofView:button preferredEdge:NSRectEdgeMinY];
}

static BOOL ReviewIsCurrent(NSTextView *view)
{
    return view && view.window && view.window == NSApp.mainWindow &&
        view.window.firstResponder == view &&
        [view.string isEqualToString:sReviewText] &&
        NSEqualRanges(view.selectedRange, sReviewSelection);
}

static BOOL IsWordCharacter(NSString *s, NSUInteger i)
{
    unichar c = [s characterAtIndex:i];
    return [[NSCharacterSet alphanumericCharacterSet] characterIsMember:c];
}

// YES if the word at `range` in `s` is a whole word: not part of a longer word,
// counting an apostrophe between letters (don't, Anne's) as part of the word.
static BOOL IsWholeWord(NSString *s, NSRange range)
{
    NSUInteger n = [s length];
    if (range.location > 0) {
        if (IsWordCharacter(s, range.location - 1)) return NO;
        unichar p = [s characterAtIndex:range.location - 1];
        if ((p == '\'' || p == 0x2019) && range.location > 1 && IsWordCharacter(s, range.location - 2)) return NO;
    }
    NSUInteger end = NSMaxRange(range);
    if (end < n) {
        if (IsWordCharacter(s, end)) return NO;
        unichar f = [s characterAtIndex:end];
        if ((f == '\'' || f == 0x2019) && end + 1 < n && IsWordCharacter(s, end + 1)) return NO;
    }
    return YES;
}

// The panel's Change button sends -checkSpelling: right after -changeSpelling:,
// within the same action. Skip that search after a refusal; the flag is
// cleared once the action is over, so a later Find Next works as usual.
static BOOL sSkipSearchAfterRefusal;

+ (BOOL)refuseStaleChangeInTextView:(NSTextView *)textView
{
    if (sReviewWord.length == 0 || (textView == sReviewView && ReviewIsCurrent(textView))) return NO;
    ShowChangeAllStatus(NSLocalizedString(@"Return to the word and choose Find Next before replacing.", @""));
    NSBeep();
    sSkipSearchAfterRefusal = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ sSkipSearchAfterRefusal = NO; });
    return YES;
}

+ (NSString *)changeAllStatus
{
    return sReplacementStatus.stringValue ?: @"";
}

+ (BOOL)skipsSearchAfterRefusedChange
{
    BOOL skip = sSkipSearchAfterRefusal;
    sSkipSearchAfterRefusal = NO;
    return skip;
}

+ (void)endReview
{
    sReviewView = nil;
    sReviewWord = nil;
    sReviewText = nil;
    sReplacementField.stringValue = @"";
    ShowChangeAllStatus(@"");
}

// The panel's "Change All" button: replace the misspelling the panel is showing
// everywhere in the document (outside the text the rules exclude) by the text in
// the panel's correction field, as one undoable change, then go on to the next
// misspelling.
+ (void)changeAll:(id)sender
{
    NSTextView *tv = sReviewView;
    NSString *word = sReviewWord;
    NSString *replacement = [sReplacementField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!ReviewIsCurrent(tv) || word.length == 0) {
        ShowChangeAllStatus(NSLocalizedString(@"Return to the word and choose Find Next before replacing.", @""));
        NSBeep(); return;
    }
    if (replacement.length == 0 || [replacement isEqualToString:word]) {
        ShowChangeAllStatus(NSLocalizedString(@"Enter a different replacement in the Change All field.", @""));
        NSBeep(); return;
    }
    ShowChangeAllStatus(@"");
    TSSpellExclusions *exclusions = [TSSpellExclusions sharedExclusions];
    [exclusions reloadIfChanged];
    TSSpellMask *mask = [exclusions maskForText:tv.string];
    NSString *masked = mask.masked;

    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    NSRange search = NSMakeRange(0, [masked length]);
    for (;;) {
        NSRange r = [masked rangeOfString:word options:NSLiteralSearch range:search];
        if (r.location == NSNotFound) break;
        search = NSMakeRange(NSMaxRange(r), [masked length] - NSMaxRange(r));
        if (!IsWholeWord(masked, r)) continue;
        NSRange original = [mask originalRangeForMaskedRange:r];
        if (original.length == 0 || [mask rangeTouchesExclusion:original]) continue;
        [ranges addObject:[NSValue valueWithRange:original]];
    }
    if ([ranges count] == 0) { NSBeep(); return; }

    NSMutableArray<NSString *> *strings = [NSMutableArray arrayWithCapacity:[ranges count]];
    for (NSUInteger k = 0; k < [ranges count]; k++) [strings addObject:replacement];
    if (![tv shouldChangeTextInRanges:ranges replacementStrings:strings]) return;
    NSUInteger firstLocation = [ranges[0] rangeValue].location;
    [tv.textStorage beginEditing];
    for (NSValue *v in [ranges reverseObjectEnumerator])
        [tv.textStorage replaceCharactersInRange:[v rangeValue] withString:replacement];
    [tv.textStorage endEditing];
    [tv didChangeText];
    [tv.undoManager setActionName:NSLocalizedString(@"Change All", @"")];

    tv.selectedRange = NSMakeRange(firstLocation + [replacement length], 0);
    TSSpellMask *fresh = [exclusions maskForText:tv.string];
    [self findNextMisspellingInTextView:tv mask:fresh];
}

// Find the current panel's table in its view hierarchy. Its contents are
// checked separately before copying a suggestion.
static NSTableView *SuggestionTable(NSView *view)
{
    if ([view isKindOfClass:NSTableView.class]) return (NSTableView *)view;
    for (NSView *sub in view.subviews) {
        NSTableView *found = SuggestionTable(sub);
        if (found) return found;
    }
    return nil;
}

// The suggestion in the given row of the panel's table, or nil.
static NSString *SuggestionAtRow(NSTableView *table, NSInteger row)
{
    id<NSTableViewDataSource> source = table.dataSource;
    if (row < 0 || row >= table.numberOfRows || table.tableColumns.count != 1 ||
        ![source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) return nil;
    id value = [source tableView:table objectValueForTableColumn:table.tableColumns.firstObject row:row];
    return ([value isKindOfClass:NSString.class] && [value length]) ? value : nil;
}

// Experimental bridge: AppKit currently uses a one-column, cell-based table
// for spelling suggestions. Its selection is not an NSSpellChecker API contract.
// Observe public table notifications without replacing AppKit's delegate or
// action. If the structure changes, leave manual replacement entry available.
+ (void)spellingSuggestionSelectionDidChange:(NSNotification *)notification
{
    if (sUpdatingSpellingPanel || !sReplacementField || !sReviewWord.length ||
        ![notification.object isKindOfClass:NSTableView.class]) return;
    NSSpellChecker *checker = NSSpellChecker.sharedSpellChecker;
    NSPanel *panel = checker.spellingPanel;
    NSTableView *table = notification.object;
    if (checker.accessoryView != sReplacementField.superview ||
        !panel.isVisible || table.window != panel ||
        table.tableColumns.count != 1 || table.numberOfSelectedRows != 1) return;
    // The standard panel's suggestion table can refuse first-responder status.
    // Identify candidate input by its event instead of requiring table focus.

    // Suppress our synchronous panel update and notifications still associated
    // with the event that started it. This does not identify every possible
    // asynchronous AppKit update. Require later input in the candidate list.
    NSEvent *event = NSApp.currentEvent;
    if (!event || event == sPanelUpdateEvent || event.window != panel) return;
    if (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeLeftMouseUp) {
        NSPoint point = [table convertPoint:event.locationInWindow fromView:nil];
        if (!NSPointInRect(point, NSIntersectionRect(table.bounds, table.visibleRect))) return;
    } else {
        // Typing can also refresh the list. Only arrow navigation counts as
        // choosing a candidate; arrows in our replacement editor must not copy.
        if (event.type != NSEventTypeKeyDown ||
            (event.modifierFlags & NSEventModifierFlagCommand) ||
            (sReplacementField.currentEditor &&
             panel.firstResponder == sReplacementField.currentEditor)) return;
        NSString *keys = event.charactersIgnoringModifiers;
        if (keys.length != 1 ||
            ([keys characterAtIndex:0] != NSUpArrowFunctionKey &&
             [keys characterAtIndex:0] != NSDownArrowFunctionKey)) return;
    }
    if (!ReviewIsCurrent(sReviewView)) return;

    NSString *value = SuggestionAtRow(table, table.selectedRow);
    if (!value) return;
    sReplacementField.stringValue = value;
    ShowChangeAllStatus(@"");
}

// BEGIN change all accessory
// The row below the Spelling and Grammar panel: the replacement field and Change
// All. The field is returned through `field`, and through `status` the label for
// what Change All reports, which TSChangeAllStatusView lays out for a popover.
// The row follows the panel's own columns, which FitChangeAllRow ties it to once
// it is in the panel; the sizes here are those of the English panel at its
// default width. The field is as high as the word field, and Change All, a
// small button as the panel's are, is centered on it, as Change is on the word
// field. AppKit puts the row 8 points above the bottom of the panel and 8 points
// below the pop-up, so the field is 16 points above the bottom, as the pop-up is
// in the panel without the row, and 12 points below the pop-up.
static NSView *TSChangeAllAccessory(id target, NSTextField * __strong *field, NSTextField * __strong *status)
{
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 431, 36)];
    NSTextField *replacement = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 8, 275.5, 24)];
    replacement.placeholderString = NSLocalizedString(@"Replacement for Change All", @"");
    replacement.autoresizingMask = NSViewWidthSizable;
    // One line that scrolls, as a search field does, not text that wraps out of sight.
    replacement.cell.wraps = NO;
    replacement.cell.scrollable = YES;
    replacement.usesSingleLineMode = YES;
    replacement.target = target;
    replacement.action = @selector(changeAll:);
    [accessory addSubview:replacement];
    NSButton *button = [NSButton buttonWithTitle:NSLocalizedString(@"Change All", @"")
                                        target:target action:@selector(changeAll:)];
    button.bezelStyle = NSBezelStylePush;
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
    button.frame = NSMakeRect(309.5, 10, 101.5, 20);
    button.autoresizingMask = NSViewMinXMargin;
    [accessory addSubview:button];
    *field = replacement;
    *status = [NSTextField wrappingLabelWithString:@""];
    return accessory;
}

// The view of the popover for what Change All reports: `status`, at most 260
// points wide, with even margins, sized to its present text.
static NSView *TSChangeAllStatusView(NSTextField *status)
{
    NSView *view = status.superview;
    if (!view) {
        view = [[NSView alloc] initWithFrame:NSZeroRect];
        [view addSubview:status];
    }
    status.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    NSSize size = [status.cell cellSizeForBounds:NSMakeRect(0, 0, 260, CGFLOAT_MAX)];
    size = NSMakeSize(ceil(size.width), ceil(size.height));
    status.frame = NSMakeRect(12, 10, size.width, size.height);
    view.frame = NSMakeRect(0, 0, size.width + 24, size.height + 20);
    return view;
}

// AppKit keeps the accessory view at the width it was given and centers it when
// the panel is resized, so the row would leave the panel's columns when the
// panel is wider and be cut off when it is narrower. The panel also lays its
// columns out for the language it is shown in: the buttons are as wide as their
// titles need. So give the row the panel's width, let it follow it, and tie the
// field to the edges of the panel's language pop-up and Change All to those of
// the panel's buttons. The sizes TSChangeAllAccessory gives remain when the
// panel's controls cannot be found.
static NSView *PanelControl(NSView *view, Class cls, NSView *skip, BOOL topmost)
{
    NSView *found = nil;
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:view];
    while (views.count) {
        NSView *v = views.lastObject;
        [views removeLastObject];
        if (v == skip) continue;
        [views addObjectsFromArray:v.subviews];
        if (![v isKindOfClass:cls]) continue;
        if (cls == NSButton.class && ([v isKindOfClass:NSPopUpButton.class] ||
                                      ((NSButton *)v).bezelStyle != NSBezelStylePush)) continue;
        NSRect r = [v convertRect:v.bounds toView:nil];
        if (!found || (topmost && NSMaxY(r) > NSMaxY([found convertRect:found.bounds toView:nil])))
            found = v;
        if (!topmost) break;
    }
    return found;
}

static void FitChangeAllRow(NSView *accessory)
{
    NSView *container = accessory.superview;
    if (!container) return;
    NSRect frame = accessory.frame;
    frame.origin.x = NSMinX(container.bounds);
    frame.size.width = NSWidth(container.bounds);
    accessory.frame = frame;
    accessory.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;

    NSView *popUp = PanelControl(container, NSPopUpButton.class, accessory, NO);
    NSView *column = PanelControl(container, NSButton.class, accessory, YES);
    NSTextField *field = nil;
    NSButton *button = nil;
    for (NSView *view in accessory.subviews) {
        if ([view isKindOfClass:NSTextField.class]) field = (NSTextField *)view;
        else if ([view isKindOfClass:NSButton.class]) button = (NSButton *)view;
    }
    if (!popUp || !column || !field || !button) return;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:popUp.leadingAnchor],
        [field.trailingAnchor constraintEqualToAnchor:popUp.trailingAnchor],
        [field.bottomAnchor constraintEqualToAnchor:accessory.bottomAnchor constant:-8],
        [field.heightAnchor constraintEqualToConstant:24],
        [button.leadingAnchor constraintEqualToAnchor:column.leadingAnchor],
        [button.trailingAnchor constraintEqualToAnchor:column.trailingAnchor],
        [button.centerYAnchor constraintEqualToAnchor:field.centerYAnchor],
    ]];
    [container layoutSubtreeIfNeeded];
}
// END change all accessory

// The replacement field remains a documented accessoryView and can always be
// edited manually. Selecting a suggestion only fills it; it does not replace text.
+ (void)installChangeAllButton
{
    if (sReplacementField) return;
    NSView *accessory = TSChangeAllAccessory(self, &sReplacementField, &sReplacementStatus);
    for (NSView *view in accessory.subviews)
        if ([view isKindOfClass:NSButton.class]) sChangeAllButton = (NSButton *)view;
    [NSSpellChecker sharedSpellChecker].accessoryView = accessory;
    FitChangeAllRow(accessory);
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(spellingSuggestionSelectionDidChange:)
        name:NSTableViewSelectionDidChangeNotification object:nil];
}

+ (NSString *)findNextMisspellingInTextView:(NSTextView *)tv mask:(TSSpellMask *)mask
{
    [self installChangeAllButton];
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSString *masked = mask.masked;
    NSInteger tag = tv.spellCheckerDocumentTag;
    sReviewView = tv;
    sReviewWord = nil;
    sReviewText = nil;
    sReplacementField.stringValue = @"";
    ShowChangeAllStatus(@"");
    NSUInteger startMasked = [mask maskedIndexForOriginalIndex:NSMaxRange(tv.selectedRange)];

    // Look from the end of the selection, then wrap round to the top.
    NSRange bad = NSMakeRange(NSNotFound, 0);
    if (startMasked < masked.length) bad = [self misspellingInMask:mask from:startMasked tag:tag];
    if (bad.location == NSNotFound && startMasked > 0) bad = [self misspellingInMask:mask from:0 tag:tag];

    if (bad.location == NSNotFound || bad.length == 0) {
        [checker updateSpellingPanelWithMisspelledWord:@""];
        NSBeep();
        return nil;
    }

    NSRange original = [mask originalRangeForMaskedRange:bad];
    [tv setSelectedRange:original];
    [self centerRange:original inTextView:tv];
    [tv showFindIndicatorForRange:original];
    // The panel looks up the suggestions and fills in its word field.
    NSString *word = [masked substringWithRange:bad];
    sReviewWord = word;
    sReviewText = [tv.string copy];
    sReviewSelection = tv.selectedRange;
    sUpdatingSpellingPanel = YES;
    sPanelUpdateEvent = NSApp.currentEvent;
    @try {
        [checker updateSpellingPanelWithMisspelledWord:word];
    } @finally {
        sUpdatingSpellingPanel = NO;
    }
    // When there is only one suggestion the panel selects it itself, while the
    // observer above is ignoring its own update, so copy it here.
    NSTableView *table = SuggestionTable(checker.spellingPanel.contentView);
    if (checker.spellingPanel.isVisible &&
        checker.accessoryView == sReplacementField.superview &&
        ReviewIsCurrent(tv) && sReplacementField.stringValue.length == 0 &&
        table.numberOfRows == 1 && table.numberOfSelectedRows == 1) {
        NSString *selected = SuggestionAtRow(table, table.selectedRow);
        // The panel may still contain a previous word's candidates. Verify its
        // sole selection against the current word through the public API.
        NSArray<NSString *> *guesses = selected ? [checker
            guessesForWordRange:NSMakeRange(0, word.length) inString:word
            language:checker.language inSpellDocumentWithTag:tag] : nil;
        if (guesses.count == 1 && [guesses.firstObject isEqualToString:selected])
            sReplacementField.stringValue = selected;
    }
    return word;
}

+ (void)showSpellingPanelForTextView:(NSTextView *)tv mask:(TSSpellMask *)mask hidePanel:(void (^)(void))hidePanel
{
    NSPanel *panel = [NSSpellChecker sharedSpellChecker].spellingPanel;
    // While the panel is shown, the menu item reads Hide Spelling and Grammar.
    if (panel.isVisible) {
        hidePanel();
        return;
    }
    // The panel is shown here, not by the text view's own showGuessPanel:. That
    // one also starts the system's search, which does not know the rules, and
    // in a long text, or when grammar is checked too, carries on after it has
    // returned. It would then select its own finding in place of the one below,
    // and show it in the panel.
    [self installChangeAllButton];
    [panel orderFront:nil];
    NSString *word = [self findNextMisspellingInTextView:tv mask:mask];

    // Do not schedule another search with a captured mask: the document or
    // selection can change before it executes. Find Next starts a fresh review.
    (void)word;
}

#pragma mark - Menu items

// The different words of `text` that are longer than one letter.
static NSArray<NSString *> *CandidateWords(NSString *text)
{
    NSMutableSet<NSString *> *candidates = [NSMutableSet set];
    if ([text length]) {
        [text enumerateSubstringsInRange:NSMakeRange(0, [text length])
                                 options:NSStringEnumerationByWords
                              usingBlock:^(NSString *w, NSRange r, NSRange er, BOOL *stop) {
            if ([w length] > 1) [candidates addObject:w];
        }];
    }
    return [candidates allObjects];
}

static void SortWords(NSMutableArray<NSString *> *words)
{
    [words sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [a localizedCaseInsensitiveCompare:b];
    }];
}

+ (NSArray<NSString *> *)learnedWordsInText:(NSString *)text
{
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSMutableArray<NSString *> *learned = [NSMutableArray array];
    for (NSString *w in CandidateWords(text))
        if ([checker hasLearnedWord:w]) [learned addObject:w];
    SortWords(learned);
    return learned;
}

// Look up words[start...] a batch at a time, letting the main run loop handle
// events between batches.
+ (void)lookUpWords:(NSArray<NSString *> *)words from:(NSUInteger)start learned:(NSMutableArray<NSString *> *)learned
         completion:(void (^)(NSArray<NSString *> *))completion
{
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSUInteger end = MIN([words count], start + 200);
    for (NSUInteger k = start; k < end; k++)
        if ([checker hasLearnedWord:words[k]]) [learned addObject:words[k]];
    if (end < [words count]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self lookUpWords:words from:end learned:learned completion:completion];
        });
        return;
    }
    SortWords(learned);
    completion(learned);
}

+ (void)findLearnedWordsInText:(NSString *)text masked:(BOOL)masked completion:(void (^)(NSArray<NSString *> *))completion
{
    NSString *copy = [text copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *checked = (masked && copy) ? [[TSSpellExclusions sharedExclusions] maskForText:copy].masked : copy;
        NSArray<NSString *> *words = CandidateWords(checked);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self lookUpWords:words from:0 learned:[NSMutableArray array] completion:completion];
        });
    });
}

+ (NSUInteger)forgetWords:(NSArray<NSString *> *)words
{
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSUInteger forgotten = 0;
    for (NSString *w in words) {
        if ([checker hasLearnedWord:w]) forgotten++;
        [checker unlearnWord:w];
    }
    return forgotten;
}

// The text view of the document being edited, for finding learned words in it.
static NSTextView *FrontTextView(void)
{
    NSTextView *tv = nil;
    NSWindow *window = NSApp.mainWindow ?: NSApp.keyWindow;
    if ([window.firstResponder isKindOfClass:[NSTextView class]]) tv = (NSTextView *)window.firstResponder;
    if (!tv) {
        @try { tv = [[[NSDocumentController sharedDocumentController] currentDocument] valueForKey:@"textView"]; }
        @catch (NSException *e) { tv = nil; }
    }
    return [tv isKindOfClass:[NSTextView class]] ? tv : nil;
}

+ (void)forgetLearnedWords:(id)sender
{
    NSTextView *tv = FrontTextView();
    // Only the words the spell checker is given can have been learned from
    // this document: with TeX-aware spelling, those of the masked text.
    BOOL masked = NO;
    if ([tv conformsToProtocol:@protocol(TSTeXAwareTextView)]) {
        id<TSTeXAwareTextView> texAware = (id<TSTeXAwareTextView>)tv; // Swift: tv as? TSTeXAwareTextView
        masked = [texAware usesTeXAwareSpellChecking];
    }
    [self forgetLearnedWordsFoundInText:tv.string masked:masked];
}

+ (void)forgetLearnedWordsFoundInText:(NSString *)text
{
    [self forgetLearnedWordsFoundInText:text masked:NO];
}

+ (void)forgetLearnedWordsFoundInText:(NSString *)text masked:(BOOL)masked
{
    // The words are looked up without blocking the application; a second
    // request while that is going on is ignored.
    static BOOL looking;
    if (looking) { NSBeep(); return; }
    looking = YES;
    [self findLearnedWordsInText:text masked:masked completion:^(NSArray<NSString *> *words) {
        looking = NO;
        [self showLearnedWords:words];
    }];
}

// BEGIN learned words alert
// The alert that lists the learned words of a document so that some can be
// forgotten; the table is returned in table.
static NSAlert *TSLearnedWordsAlert(NSString *language, id<NSTableViewDataSource> list, NSTableView * __strong *table)
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"Forget learned words", @"");
    alert.informativeText = [NSString stringWithFormat:NSLocalizedString(
        @"These words in this document have been learned for %@. Select the ones to forget. Shift-click or Command-click selects several.", @""), language];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 340, 220)];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    NSTableView *wordsTable = [[NSTableView alloc] initWithFrame:scroll.bounds];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"word"];
    column.width = 316;
    [wordsTable addTableColumn:column];
    wordsTable.headerView = nil;
    wordsTable.allowsMultipleSelection = YES;
    wordsTable.dataSource = list;
    [wordsTable reloadData];
    scroll.documentView = wordsTable;
    alert.accessoryView = scroll;
    // The user chose to forget them: Forget Selected is the default button, not red (Human Interface Guidelines, Alerts).
    [alert addButtonWithTitle:NSLocalizedString(@"Forget Selected", @"")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"")].keyEquivalent = @"\e";
    *table = wordsTable;
    return alert;
}
// END learned words alert

+ (void)showLearnedWords:(NSArray<NSString *> *)words
{
    NSSpellChecker *checker = [NSSpellChecker sharedSpellChecker];
    NSString *language = checker.language ?: @"";

    NSAlert *alert = [[NSAlert alloc] init];
    if ([words count] == 0) {
        alert.messageText = NSLocalizedString(@"No learned words in this document", @"");
        alert.informativeText = [NSString stringWithFormat:NSLocalizedString(
            @"None of the words in this document have been learned for %@.", @""), language];
        [alert runModal];
        return;
    }

    TSLearnedWordsList *list = [[TSLearnedWordsList alloc] init];
    list.words = words;
    NSTableView *table = nil;
    alert = TSLearnedWordsAlert(language, list, &table);
    alert.window.initialFirstResponder = table;

    if ([alert runModal] != NSAlertFirstButtonReturn) return;
    NSIndexSet *chosen = table.selectedRowIndexes;
    if ([chosen count] == 0) return;
    NSArray<NSString *> *selected = [list.words objectsAtIndexes:chosen];
    NSUInteger forgotten = [self forgetWords:selected];

    NSAlert *done = [[NSAlert alloc] init];
    done.messageText = [NSString stringWithFormat:forgotten == 1 ? NSLocalizedString(@"Forgot %lu word.", @"")
                                                                 : NSLocalizedString(@"Forgot %lu words.", @""), (unsigned long)forgotten];
    [done runModal];
}

// The exclusion rules apply only to TeX-aware spell checking, so they can be
// edited only while it is on.
+ (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(editSpellingExclusions:))
        return [[NSUserDefaults standardUserDefaults] boolForKey:@"TeXAwareSpellChecking"];
    return YES;
}

// The rules file is opened for editing in TeXShop, like the command completion file, also
// when an external editor is used for sources: TSDocument reads and saves it as plain UTF-8,
// the only encoding it is read in, however it is opened.
+ (void)editSpellingExclusions:(id)sender
{
    [TSSpellExclusions installDefaultRulesIfNeeded];
    NSString *path = [TSSpellExclusions userRulesPath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    NSURL *url = [NSURL fileURLWithPath:path];
    NSDocumentController *controller = [NSDocumentController sharedDocumentController];
    if ([controller conformsToProtocol:@protocol(TSOwnTextFileOpening)]) {
        id<TSOwnTextFileOpening> opener = (id<TSOwnTextFileOpening>)controller; // Swift: controller as? TSOwnTextFileOpening
        [opener openOwnTextFileAtURL:url completionHandler:nil];
    } else
        [controller openDocumentWithContentsOfURL:url display:YES
                                completionHandler:^(NSDocument *document, BOOL wasOpen, NSError *error) {}];
}

static NSMenuItem *FindMenuItemWithAction(NSMenu *menu, SEL action)
{
    for (NSMenuItem *item in menu.itemArray) {
        if (item.action == action) return item;
        if (item.submenu) {
            NSMenuItem *found = FindMenuItemWithAction(item.submenu, action);
            if (found) return found;
        }
    }
    return nil;
}

// A mode change invalidates the review and its replacement field. Only remove
// our own accessory; AppKit or another component may have installed one.
+ (void)preferencesDidChange
{
    [NSNotificationCenter.defaultCenter removeObserver:self
        name:NSTableViewSelectionDidChangeNotification object:nil];
    sPanelUpdateEvent = nil;
    sReviewView = nil;
    sReviewWord = nil;
    sReviewText = nil;
    if (sReplacementField) {
        NSView *accessory = sReplacementField.superview;
        NSSpellChecker *checker = NSSpellChecker.sharedSpellChecker;
        if (checker.accessoryView == accessory) checker.accessoryView = nil;
        [sStatusPopover close];
        sReplacementField = nil;
        sReplacementStatus = nil;
        sChangeAllButton = nil;
    }
    for (NSWindow *window in NSApp.windows)
        [self refreshSpellingInView:window.contentView];
}

+ (void)refreshSpellingInView:(NSView *)view
{
    if ([view isKindOfClass:NSTextView.class] &&
        [view respondsToSelector:@selector(usesTeXAwareSpellChecking)]) {
        NSTextView *textView = (NSTextView *)view;
        NSRange range = NSMakeRange(0, textView.string.length);
        [textView setSpellingState:0 range:range];
        if (textView.continuousSpellCheckingEnabled && range.length)
            [textView checkTextInRange:range types:NSTextCheckingTypeSpelling options:@{}];
    }
    for (NSView *child in view.subviews) [self refreshSpellingInView:child];
}

+ (void)installMenuItems
{
    NSMenuItem *check = FindMenuItemWithAction([NSApp mainMenu], @selector(checkSpelling:));
    NSMenu *menu = check.menu;
    if (!menu) return;
    if ([menu indexOfItemWithTarget:self andAction:@selector(forgetLearnedWords:)] >= 0) return;

    NSInteger at = [menu indexOfItem:check] + 1;
    NSMenuItem *forget = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Forget Learned Words…", @"")
                                                    action:@selector(forgetLearnedWords:) keyEquivalent:@""];
    forget.target = self;
    NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Edit Spelling Exclusions…", @"")
                                                  action:@selector(editSpellingExclusions:) keyEquivalent:@""];
    edit.target = self;
    [menu insertItem:forget atIndex:at];
    [menu insertItem:edit atIndex:at + 1];
}

@end


#pragma mark - Mask cache

@implementation TSSpellMaskCache {
    __weak NSTextStorage *_storage;
    TSSpellMask *_mask;                         // nil when the text or the rules changed since it was made
    NSUInteger _rulesGeneration;                // of the rules _mask was made with
    NSUInteger _edits;                          // changes to the characters so far
    NSTimeInterval _lastEdit;
    NSUInteger _job;                            // number of the latest masking started
    BOOL _waiting;                              // a long text is to be masked when editing pauses
    NSMutableArray<NSValue *> *_unmasked;       // ranges checked while there was no mask
}

static char sCacheKey;
static NSUInteger sDeferredLength = 200000;
static NSTimeInterval sPauseDelay = 0.5;

+ (NSUInteger)deferredLength { return sDeferredLength; }
+ (void)setDeferredLength:(NSUInteger)length { sDeferredLength = length; }
+ (NSTimeInterval)pauseDelay { return sPauseDelay; }
+ (void)setPauseDelay:(NSTimeInterval)delay { sPauseDelay = delay; }

+ (TSSpellMaskCache *)cacheForTextStorage:(NSTextStorage *)storage
{
    if (!storage) return nil;
    TSSpellMaskCache *cache = objc_getAssociatedObject(storage, &sCacheKey);
    if (!cache) {
        cache = [[self alloc] initWithTextStorage:storage];
        objc_setAssociatedObject(storage, &sCacheKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return cache;
}

- (instancetype)initWithTextStorage:(NSTextStorage *)storage
{
    if ((self = [super init])) {
        _storage = storage;
        _unmasked = [NSMutableArray array];
        // Edits in any pane, undo and reloads all go through the storage.
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(storageEdited:)
                                                     name:NSTextStorageDidProcessEditingNotification object:storage];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)storageEdited:(NSNotification *)notification
{
    NSTextStorage *storage = notification.object;
    if (!(storage.editedMask & NSTextStorageEditedCharacters)) return;
    _edits++;
    _lastEdit = NSProcessInfo.processInfo.systemUptime;
    _mask = nil;
    // Keep the ranges waiting for a mask in step with the text; those the edit
    // touches are checked again by the system anyway.
    NSRange edited = storage.editedRange;
    NSInteger delta = storage.changeInLength;
    NSUInteger replacedEnd = (NSUInteger)((NSInteger)NSMaxRange(edited) - delta);
    NSMutableArray<NSValue *> *kept = [NSMutableArray arrayWithCapacity:_unmasked.count];
    for (NSValue *value in _unmasked) {
        NSRange r = value.rangeValue;
        if (NSMaxRange(r) < edited.location) [kept addObject:value];
        else if (r.location > replacedEnd) [kept addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)((NSInteger)r.location + delta), r.length)]];
    }
    _unmasked = kept;
    if (_waiting) [self scheduleMasking];
}

- (void)invalidate
{
    _mask = nil;
}

- (TSSpellMask *)maskForCheckingRange:(NSRange)range
{
    NSTextStorage *storage = _storage;
    if (!storage) return nil;
    TSSpellExclusions *exclusions = [TSSpellExclusions sharedExclusions];
    [exclusions reloadIfChanged];
    if (_mask && _rulesGeneration == exclusions.generation) return _mask;
    if (storage.length < sDeferredLength) return [self freshMask];
    if (range.location != NSNotFound) [_unmasked addObject:[NSValue valueWithRange:range]];
    if (!_waiting) {
        _waiting = YES;
        [self scheduleMasking];
    }
    return nil;
}

- (TSSpellMask *)freshMask
{
    NSTextStorage *storage = _storage;
    if (!storage) return nil;
    TSSpellExclusions *exclusions = [TSSpellExclusions sharedExclusions];
    [exclusions reloadIfChanged];
    NSUInteger generation = exclusions.generation;
    _job++;                                     // any masking under way is out of date
    TSSpellMask *mask = [exclusions maskForText:[storage.string copy]];
    [self installMask:mask rulesGeneration:generation];
    return mask;
}

// Mask the text once editing has paused.
- (void)scheduleMasking
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startMasking) object:nil];
    NSTimeInterval delay = MAX(0, _lastEdit + sPauseDelay - NSProcessInfo.processInfo.systemUptime);
    [self performSelector:@selector(startMasking) withObject:nil afterDelay:delay inModes:@[NSRunLoopCommonModes]];
}

// Mask a copy of the text off the main thread. The result is used only if the
// text has not changed in the meantime; if it has, the edit has scheduled
// another masking.
- (void)startMasking
{
    NSTextStorage *storage = _storage;
    if (!storage || !_waiting) return;
    TSSpellExclusions *exclusions = [TSSpellExclusions sharedExclusions];
    NSString *text = [storage.string copy];
    NSUInteger edits = _edits, generation = exclusions.generation, job = ++_job;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        TSSpellMask *mask = [exclusions maskForText:text];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (job != self->_job || edits != self->_edits) return;
            [self installMask:mask rulesGeneration:generation];
        });
    });
}

// Make `mask` the current one, and remove the marks the check while typing set,
// while there was no mask, where the mask excludes the text.
- (void)installMask:(TSSpellMask *)mask rulesGeneration:(NSUInteger)generation
{
    _mask = mask;
    _rulesGeneration = generation;
    _waiting = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startMasking) object:nil];
    NSArray<NSValue *> *ranges = _unmasked;
    _unmasked = [NSMutableArray array];
    NSTextStorage *storage = _storage;
    if (!storage || ranges.count == 0) return;
    NSMutableArray<NSTextView *> *views = [NSMutableArray array];
    for (NSLayoutManager *layoutManager in storage.layoutManagers)
        for (NSTextContainer *container in layoutManager.textContainers) {
            NSTextView *view = container.textView;
            if (![view conformsToProtocol:@protocol(TSTeXAwareTextView)])
                continue;
            id<TSTeXAwareTextView> texAware = (id<TSTeXAwareTextView>)view; // Swift: view as? TSTeXAwareTextView
            if ([texAware usesTeXAwareSpellChecking])
                [views addObject:view];
        }
    for (NSValue *value in ranges) {
        NSRange r = value.rangeValue;
        if (r.length == 0 || NSMaxRange(r) > storage.length) continue;
        if (![TSSpellSupport mask:mask excludesSpellingInRange:r]) continue;
        for (NSTextView *view in views) [view setSpellingState:0 range:r];
    }
}

@end
