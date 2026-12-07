#!/usr/bin/env python3
"""The Advanced Find engine gives the same results as the engine it replaced (e70cd32e7, before it was rewritten).

The engine of that revision is taken out of git into a temporary folder each time (`git show`) and built there; the
repository keeps no copy of it. One driver is built twice, against the earlier engine and against the current one, and
the two are run on the same inputs; their outputs must be the same line for line.

Inputs: documents of the repository (the manual, the Changes document, Japanese Command Completion sources, the
Japanese help pages, the Japanese release notes and the Japanese split sample document), a text made of the find and
replacement strings of the bundled multiple replacement sets, any file given with --documents, and random texts.

Compared: Find All, Find Next and Find Previous (with and without wrapping, with and without the selection), searching
in the selection, whole words, plain text and regular expressions (OgreKit replacement syntax, the yen sign, comments
and white space), Replace, Replace All (the whole text afterwards, the selection, the length changes and where carets
go), Replace All in the selection, the bundled multiple replacement sets on whole texts and in selections, and the
highlights of every rule. Line endings, tab-separated rules, rule JSON and replacement templates on random input.

A difference fails the test unless it is listed, word for word, in a table of intended differences (INTENDED_TABLE,
see INTENDED_REASON, and REPLACE_TABLE, see REPLACE_REASONS). A document of the repository that is missing fails the test, and so does a document given with
--documents that is missing or cannot be read as UTF-8; in a folder given with --documents, only files of the kinds in
DOCUMENT_SUFFIXES are read, and a subfolder that cannot be listed or a broken link fails the test too.
With --mutations, broken copies of the current engine must make the comparison fail."""
from pathlib import Path
import argparse, concurrent.futures, contextlib, hashlib, io, json, os, re, shutil, stat, subprocess, sys, tempfile, time

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / 'Tests'))
from source_tree import include_args

BASE = 'e70cd32e7'
FIND = root / 'Sources/Find'
COMMON = ['TSRegexFindOptions', 'TSRegexFindPattern', 'TSRegexReplacementTemplate', 'TSRegexFindReplacement',
          'TSRegexReplaceAllResult', 'TSRegexMultipleReplace', 'TSRegexReplacementRule', 'TSRegexPatternLexer',
          'TSRegexOnigmoIncompatibility']
OLD_ENGINE = COMMON + ['TSRegexTextFind']
NEW_ENGINE = COMMON + ['TSRegexSearch']
# Headers outside Sources/Find that the engine of the base revision includes, taken from that revision too.
OLD_EXTRA_HEADERS = ['Sources/Syntax/TSSyntaxRole.h']

# The bundled multiple replacement sets, by name: each must be there and be read, or the test fails.
SET_FOLDER = 'Resources/MultipleReplaceSamples'
SET_NAMES = ['AjmacrosToUnicode.json', 'UnicodeToAjmacros.json']
SETS = [root / SET_FOLDER / name for name in SET_NAMES]
# The most random cases a seed may ask for, here and in the driver (MAX_CASES), and the most seeds.
MAX_CASES = 1000000
MAX_SEEDS = 1000

# The queries of the driver's Documents(); a document run gives this many cases, and three for each set.
QUERY_COUNT = 29
SELECTIONS_PER_SET = 3


def tracked(folder, suffix):
    """The files under `folder` that git tracks at HEAD and end in `suffix`: what the repository is meant to hold
    there, whatever is left in the working tree."""
    result = subprocess.run(['git', '-C', str(root), 'ls-tree', '-r', '-z', '--name-only', 'HEAD', '--', folder], capture_output=True)
    if result.returncode != 0:
        raise SystemExit(f'FAIL: git ls-tree {folder}: {result.stderr.decode(errors="replace")}')
    return sorted(p for p in result.stdout.decode('utf-8').split('\0') if p.endswith(suffix))


# A subfolder of the split sample whose loss the test must notice.
SPLIT_SUBFOLDER = 'Documentation/Screenshot-samples/SplitDocument/ja/fourier/chapters'

# The documents of the repository: fixed files, and the files git tracks in two folders. Each must be there.
DOCUMENTS = [
    ('Manual.tex', ['DocumentSources/Manual Source/Manual.tex']),
    ('Changes.tex', ['DocumentSources/ChangesDocument/Changes.tex']),
    ('Command Completion Quick Start Ja.tex', ['DocumentSources/Command Completion Quick Start Source/Command Completion Quick Start Ja.tex']),
    ('CommandCompletion4TeXShopJa.tex', ['DocumentSources/Source-for-Documents/Command Completion For TeXShop Source/CommandCompletion4TeXShopJa.tex']),
    ('6.00-ja.md', ['Documentation/Releases/6.00-ja.md']),
    ('Japanese help pages', tracked('Resources/Interfaces/ja.lproj/TeXShopHelp', '.htm')),
    ('Japanese split sample', ['Documentation/Screenshot-samples/Fourier-ja.tex', *tracked('Documentation/Screenshot-samples/SplitDocument/ja', '.tex')]),
]

# The differences that are meant. Only the whole-word searches of the surrogates run (seed 1, SURROGATE_CASES cases)
# whose find string holds half of a surrogate pair (#L) may differ, and only exactly as the table lists them: the case,
# the earlier result and the current result. Any other difference fails, and so does a listed one that is gone.
INTENDED_REASON = ('A whole-word search for a find string that holds half of a surrogate pair. The current engine judges '
                   'the ends of a match by the code units of the match alone, so half of a pair is no word character; the '
                   'earlier one judged them otherwise. Such a find string is no valid text and cannot be typed.')
INTENDED_TABLE = root / 'Tests/Fixtures/FindEngineSurrogateDifferences.json'
SURROGATES_RUN = 'surrogates'
# Also meant: two changes of Replace (the selected match, replaced by itself), listed exactly like the surrogates. Each
# entry must differ in the line of Replace alone, and is checked for its kind when the table is read:
# - "caret": the earlier engine searched the empty range of the caret itself, so it found empty matches that a search
#   of the whole text does not have there (inside a longer match, and \B at the end of the text, where ICU reads \b and
#   \B the other way round) and missed \b at the end. The current one takes the empty match that the whole text has at
#   the caret (the line "whole"), or none.
# - "text before": OgreKit's \- is the text since the match before, as Replace All has it; the earlier engine gave the
#   text since the selection, which is nothing for a selected match.
REPLACE_REASONS = {
    'caret': ('Replace of a caret. The earlier engine searched the empty range of the caret alone, which can hold an empty '
              'match that the whole text has not there, or miss \\b at the end of the text; the current one takes the '
              'empty match that the whole text has at the caret, or none.'),
    'text before': ('OgreKit\'s \\- in Replace. The current engine gives the text since the match before, as Replace All '
                    'does; the earlier one gave the text since the selection, which is nothing for a selected match.'),
}
REPLACE_TABLE = root / 'Tests/Fixtures/FindEngineReplaceDifferences.json'
SURROGATE_CASES = 12000

# The kinds of files read from a folder given with --documents. A file given by itself is read whatever its kind.
DOCUMENT_SUFFIXES = ('.tex', '.txt', '.md', '.htm', '.html', '.sty', '.bib')

# Short documents made by the test: shorter than a selection of the test, and either side of 800 characters, where the
# many short selections of a document change from every fourth character to wider steps.
SHORT_DOCUMENT_LINE = '\\section{eeeeeeee} begin の検索 in TeX % note\n'
SHORT_DOCUMENT_LENGTHS = [4, 8, 799, 800]
# The short document of 800 characters again, under names that hold a tab, and a line break followed by "#".
ODD_NAMES = [('short document of 800 characters, in a file with a tab in its name', 'short\twith a tab.tex'),
             ('short document of 800 characters, in a file with a line break in its name', 'short\n# with a line break.tex')]


def intended_table():
    """The listed differences: (header, earlier lines, current lines) → its entry."""
    table = {}
    for entry in json.loads(INTENDED_TABLE.read_text(encoding='utf-8')):
        if not entry['case'].startswith('#L '):
            raise SystemExit(f'{INTENDED_TABLE.name}: only #L cases may differ: {entry["case"]}')
        table[(entry['case'], tuple(entry['earlier']), tuple(entry['current']))] = entry
    return table


def replace_problem(entry):
    """Why `entry` of REPLACE_TABLE is no change of Replace of its kind, or None."""
    if entry.get('kind') not in REPLACE_REASONS:
        return 'of no known kind'
    if not entry['run'].startswith('random seed ') or not entry['case'].startswith('#R '):
        return 'not a random case'
    earlier, current = entry['earlier'], entry['current']
    replaced = [i for i, line in enumerate(earlier) if line.startswith(' one ')]
    if len(earlier) != len(current) or len(replaced) != 1 or [i for i in range(len(earlier)) if earlier[i] != current[i]] != replaced:
        return 'differs in more than the line of Replace'
    before, after = earlier[replaced[0]], current[replaced[0]]
    selection = re.match(r' sel (\{\d+, \d+\})', next((l for l in current if l.startswith(' sel ')), ''))
    if not selection:
        return 'no selection'
    if entry['kind'] == 'caret':
        caret = re.fullmatch(r'\{(\d+), 0\}', selection[1])
        if not caret:
            return 'the selection is no caret'
        at = '{%s, 0}' % caret[1]
        found = next((l for l in current if l.startswith(' whole ')), '')
        if not (after.startswith(f' one {at} ') if at in found else after == ' one nil '):
            return 'Replace does not take the empty match of the whole text at the caret, or none'
        return None
    template = next((l for l in current if l.startswith(' tpl ')), '')
    if not template.startswith(' tpl ogrekit ') or '\\-' not in template:
        return 'the replacement is no OgreKit template with \\-'
    if not before.startswith(f' one {selection[1]} ') or not after.startswith(f' one {selection[1]} '):
        return 'Replace does not replace the selected match in both'
    if selection[1] not in next((l for l in current if l.startswith(' whole ')), ''):
        return 'the selection is no match of the whole text'
    return None


def replace_table():
    """The listed differences of Replace: (run, header, earlier lines, current lines) → entry."""
    table = {}
    for entry in json.loads(REPLACE_TABLE.read_text(encoding='utf-8')):
        problem = replace_problem(entry)
        if problem:
            raise SystemExit(f'{REPLACE_TABLE.name}: {problem}: {entry["case"]}')
        table[(entry['run'], entry['case'], tuple(entry['earlier']), tuple(entry['current']))] = entry
    return table

PROGRAM = r'''
#import <Foundation/Foundation.h>
#define MAX_CASES 1000000u
#import <CommonCrypto/CommonDigest.h>
#ifdef OLD
#import "TSRegexTextFind.h"
#define SEARCH TSRegexTextFind
#define FINDALL matchRangesWithCancellation
#define FINDALLG matchRangesWithGroupRanges
#define NEXT(s, m, f, a, w, d) [s nextMatchInRanges:m forward:f includingSelection:a wraps:w wrapped:d]
#define REPSEL replacementInSelectionWithTemplate
#define REPALL replaceAllWithTemplate
#define LE TSRegexStringByReplacingLineEndings
#define HL matchRangesInString
#define SR scopeRanges
#else
#import "TSRegexSearch.h"
#define SEARCH TSRegexSearch
#define FINDALL findAllWithCancellation
#define FINDALLG findAllWithGroupRanges
#define NEXT(s, m, f, a, w, d) [s rangeToSelectAmongMatches:m forward:f acceptsSelection:a wrapAround:w didWrap:d]
#define REPSEL replacementOfSelectedMatchWithTemplate
#define REPALL replaceEveryMatchWithTemplate
#define LE TSRegexStringWithLineEnding
#define HL matchesOfEveryRuleInString
#define SR searchRanges
#endif
#import "TSRegexMultipleReplace.h"
#import "TSRegexReplacementRule.h"

static uint32_t st = 1;
static uint32_t rnd(uint32_t n) { st = st * 1664525u + 1013904223u; return n ? (st >> 8) % n : 0; }
static FILE *output;
static void P(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void P(NSString *format, ...)
{
    va_list list;
    va_start(list, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:list];
    va_end(list);
    fputs(line.UTF8String, output);
}
/// A string as ASCII, every other unit as \uXXXX.
static NSString *Sh(NSString *s)
{
    NSMutableString *r = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c >= 0x20 && c < 0x7f) [r appendFormat:@"%C", c]; else [r appendFormat:@"\\u%04X", c];
    }
    return r;
}
static NSString *Rs(NSArray<NSValue *> *_Nullable a)
{
    if (!a) return @"nil";
    NSMutableString *r = [NSMutableString string];
    for (NSValue *v in a) [r appendString:NSStringFromRange(v.rangeValue)];
    return r;
}
static NSString *Digest(NSData *data)
{
    unsigned char d[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, d);
    NSMutableString *r = [NSMutableString string];
    for (int i = 0; i < 10; i++) [r appendFormat:@"%02x", d[i]];
    return r;
}
static NSString *TextDigest(NSString *s) { return [NSString stringWithFormat:@"%lu:%@", (unsigned long)s.length, Digest([s dataUsingEncoding:NSUTF16LittleEndianStringEncoding])]; }
/// A long list of ranges as its count, its first ranges and a digest of all.
static NSString *RangesDigest(NSArray<NSValue *> *_Nullable a)
{
    if (!a) return @"nil";
    NSMutableData *d = [NSMutableData data];
    for (NSValue *v in a) { NSRange r = v.rangeValue; [d appendBytes:&r length:sizeof r]; }
    return [NSString stringWithFormat:@"%lu %@ %@", (unsigned long)a.count, Rs([a subarrayWithRange:NSMakeRange(0, MIN(a.count, (NSUInteger)4))]), Digest(d)];
}
static NSString *Applied(NSString *text, NSArray<TSRegexFindReplacement *> *replacements)
{
    NSMutableString *m = [text mutableCopy];
    for (TSRegexFindReplacement *r in replacements.reverseObjectEnumerator)
        [m replaceCharactersInRange:r.range withString:r.string];
    return m;
}
static NSArray<NSValue *> *V(NSUInteger location, NSUInteger length) { return @[[NSValue valueWithRange:NSMakeRange(location, length)]]; }

#pragma mark Documents

typedef struct { NSString *find; TSRegexFindOptions options; NSString *replace; TSRegexReplacementSyntax syntax; } Query;

static void DocumentCase(NSString *name, NSString *text, NSUInteger qi, Query q)
{
    P(@"#D q%lu /%@/ %lx >%@< %ld\n", (unsigned long)qi, Sh(q.find), (unsigned long)q.options, Sh(q.replace), (long)q.syntax);
    NSError *error = nil;
    TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:q.find options:q.options error:&error];
    if (!pattern) { P(@" pattern error %ld\n", (long)error.code); return; }
    TSRegexReplacementTemplate *template = [[TSRegexReplacementTemplate alloc] initWithString:q.replace pattern:pattern syntax:q.syntax];
    NSUInteger length = text.length;
    SEARCH *whole = [[SEARCH alloc] initWithString:text pattern:pattern lineEnding:nil selectedRanges:V(0, 0) inSelection:NO error:&error];
    NSArray<NSValue *> *all = [whole FINDALL:nil];
    P(@" all %@\n", RangesDigest(all));
    // Find Next and Find Previous from carets and selections spread over the text.
    NSMutableString *next = [NSMutableString string];
    for (NSUInteger k = 0; k <= 16; k++) {
        NSUInteger at = length * k / 16;
        for (NSUInteger width = 0; width <= 6; width += 6) {
            NSRange selection = NSMakeRange(at, MIN(width, length - at));
            SEARCH *from = [[SEARCH alloc] initWithString:text pattern:pattern lineEnding:nil selectedRanges:@[[NSValue valueWithRange:selection]] inSelection:NO error:NULL];
            for (int f = 0; f < 2; f++) for (int a = 0; a < 2; a++) for (int w = 0; w < 2; w++) {
                BOOL wrapped = NO;
                NSRange found = NEXT(from, all, f, a, w, &wrapped);
                [next appendFormat:@"%@%d ", found.location == NSNotFound ? @"-" : NSStringFromRange(found), wrapped];
            }
        }
    }
    P(@" next %@\n", next);
    // Replace All in the whole text.
    TSRegexReplaceAllResult *replaced = [whole REPALL:template cancellation:^BOOL { return NO; }];
    NSMutableString *carets = [NSMutableString string];
    for (NSUInteger k = 0; k <= 32; k++) [carets appendFormat:@"%lu ", (unsigned long)[replaced locationByFollowingEdits:length * k / 32]];
    P(@" all-replaced n=%lu parts=%lu text=%@ sel=%@ edits=%@ carets=%@\n", (unsigned long)replaced.numberOfMatches, (unsigned long)replaced.replacements.count,
      TextDigest(Applied(text, replaced.replacements)), Rs(replaced.selectedRanges), Digest(replaced.matchEdits), carets);
    // In selections: one range, three ranges, and many short ones.
    // Many short ranges, apart from each other: each starts past the end of the one before.
    NSMutableArray<NSValue *> *many = [NSMutableArray array];
    NSUInteger step = MAX((NSUInteger)4, length / 400);
    for (NSUInteger at = 0; at + 3 <= length && many.count < 400; at += step) [many addObject:[NSValue valueWithRange:NSMakeRange(at, 3)]];
    for (NSUInteger i = 1; i < many.count; i++)
        if (NSMaxRange(many[i - 1].rangeValue) >= many[i].rangeValue.location) { P(@" overlapping selection\n"); exit(4); }
    NSArray *selections = @[V(length / 4, length / 4),
                            @[[NSValue valueWithRange:NSMakeRange(length / 2, length / 10)], [NSValue valueWithRange:NSMakeRange(length / 10, length / 10)], [NSValue valueWithRange:NSMakeRange(length * 8 / 10, length / 10)]],
                            many];
    for (NSArray<NSValue *> *selection in selections) {
        if (selection.count == 0) continue;
        SEARCH *inside = [[SEARCH alloc] initWithString:text pattern:pattern lineEnding:nil selectedRanges:selection inSelection:YES error:&error];
        if (!inside) { P(@" sel error %ld\n", (long)error.code); continue; }
        NSArray<NSValue *> *found = [inside FINDALL:nil];
        BOOL wrapped = NO;
        NSRange first = NEXT(inside, found, YES, NO, YES, &wrapped), last = NEXT(inside, found, NO, NO, YES, &wrapped);
        TSRegexFindReplacement *one = [inside REPSEL:template];
        TSRegexReplaceAllResult *r = [inside REPALL:template cancellation:^BOOL { return NO; }];
        P(@" sel %@ all %@ first %@ last %@ one %@ %@ replaced n=%lu text=%@ sel=%@ edits=%@\n", RangesDigest(selection), RangesDigest(found),
          NSStringFromRange(first), NSStringFromRange(last), one ? NSStringFromRange(one.range) : @"-", one ? Sh(one.string) : @"",
          (unsigned long)r.numberOfMatches, TextDigest(Applied(text, r.replacements)), RangesDigest(r.selectedRanges), Digest(r.matchEdits));
    }
}

static void SetCase(NSString *name, NSString *text, NSString *setName, TSRegexMultipleReplace *set)
{
    NSUInteger length = text.length;
    NSArray *selections = @[V(0, 0), V(length / 3, length / 3),
                            @[[NSValue valueWithRange:NSMakeRange(length / 2, length / 8)], [NSValue valueWithRange:NSMakeRange(length / 8, length / 8)]]];
    for (NSUInteger i = 0; i < selections.count; i++) {
        BOOL inSelection = i > 0;
        P(@"#M set %@ selection %@\n", Sh(setName), Rs(selections[i]));
        TSRegexMultipleReplaceResult *r = [set applyToString:text selectedRanges:selections[i] inSelection:inSelection lineEnding:nil cancellation:^BOOL { return NO; }];
        NSUInteger total = 0;
        for (NSNumber *count in r.counts) total += count.unsignedIntegerValue;
        NSMutableData *counts = [NSMutableData data];
        for (NSNumber *count in r.counts) { NSUInteger c = count.unsignedIntegerValue; [counts appendBytes:&c length:sizeof c]; }
        P(@" text=%@ sel=%@ matches=%lu counts=%@ errors=%lu\n", TextDigest(r.string), Rs(r.selectedRanges), (unsigned long)total, Digest(counts), (unsigned long)r.errors.count);
        P(@" highlights %@\n", RangesDigest([set HL:text selectedRanges:selections[i] inSelection:inSelection lineEnding:nil cancellation:nil]));
    }
}

/// A list in JSON, or nil.
static id ReadJSON(NSString *path)
{
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:(NSData *)data options:0 error:NULL] : nil;
}

static int Documents(NSString *listPath, NSString *setsPath, BOOL withQueries)
{
    // The documents: a JSON array of {"name": …, "files": […]}, the files of a document joined in one text. The sets:
    // a JSON array of paths.
    NSArray<NSDictionary<NSString *, id> *> *list = ReadJSON(listPath);
    NSArray<NSString *> *setList = ReadJSON(setsPath);
    if (![list isKindOfClass:NSArray.class] || ![setList isKindOfClass:NSArray.class]) return 2;
    const TSRegexFindOptions R = TSRegexFindRegularExpression, A = TSRegexFindAnchorsMatchLines, U = TSRegexFindUnescapesReplacement;
    const TSRegexReplacementSyntax I = TSRegexReplacementSyntaxICU, O = TSRegexReplacementSyntaxOgreKit;
    Query queries[] = {
        {@"\\section", 0, @"\\chapter", I},
        {@"begin", TSRegexFindWholeWord, @"BEGIN", I},
        {@"tex", TSRegexFindIgnoreCase, @"TeX", I},
        {@"e", TSRegexFindIgnoreDiacritics | TSRegexFindIgnoreCase, @"", I},
        {@"ＴｅＸ", TSRegexFindIgnoreWidth, @"TeX", I},
        {@"の", 0, @"之", I},
        {@"検索", TSRegexFindWholeWord, @"さがす", I},
        {@"in", TSRegexFindWholeWord, @"IN", I},
        {@"begin end", TSRegexFindDelimitByWhitespace, @"-", I},
        {@"{", 0, @"{{", I},
        {@"\n", 0, @"\n\n", I},
        {@"\\\\[a-zA-Z]+", R | A, @"<$0>", I},
        {@"\\\\(begin|end)\\{([^{}]*)\\}", R | A, @"\\\\$1[$2]", I},
        {@"\\\\(begin|end)\\{([^{}]*)\\}", R | A, @"\\\\\\1[\\2]", O},
        {@"\\\\(sub)*section\\*?\\{(.*?)\\}", R | A | U, @"§\\0\\t\\1|\\2", O},
        {@"¥¥(sub)*section", R | A | TSRegexFindYenIsBackslash, @"¥¥part", I},
        {@"(?<cmd> \\\\ [a-z]+ )  # a command\n  \\{", R | A | TSRegexFindAllowCommentsAndWhitespace, @"${cmd}(", I},
        {@"^%.*$", R | A, @"", I},
        {@"\\s+$", R | A, @"", I},
        {@"\\R", R | U, @"\\n", I},
        {@"\\p{Han}+", R, @"[$0]", I},
        {@"[\\p{Hiragana}\\p{Katakana}]{2,}", R, @"$0$0", I},
        {@"(?<=\\{)\\w+(?=\\})", R, @"X", I},
        {@"\\b\\w{5}\\b", R | TSRegexFindIgnoreCase, @"$0", I},
        {@"x*", R | TSRegexFindIgnoreEmptyMatches, @"-", I},
        {@"\\b", R | TSRegexFindUnicodeWordBoundaries, @"|", I},
        {@"$", R | A, @";", I},
        {@"(.)\\1", R | TSRegexFindDotMatchesLineSeparators, @"\\1", O},
        {@"[.*+?]", R | TSRegexFindIgnoreMetacharacters, @"!", I},
    };
    NSMutableArray<NSArray *> *sets = [NSMutableArray array];
    for (NSString *path in setList) {
        if (![path isKindOfClass:NSString.class]) return 2;
        NSData *data = [NSData dataWithContentsOfFile:path];
        TSRegexMultipleReplace *set = data ? [[TSRegexMultipleReplace alloc] initWithJSONData:(NSData *)data error:NULL] : nil;
        // A set that cannot be read stops the run: both engines failing alike must not pass as the same result.
        if (!set) { fprintf(stderr, "cannot read the set %s\n", path.fileSystemRepresentation); return 4; }
        [sets addObject:@[path.lastPathComponent, set]];
    }
    for (NSDictionary<NSString *, id> *document in list) {
        NSString *name = document[@"name"];
        NSArray<NSString *> *files = document[@"files"];
        if (![name isKindOfClass:NSString.class] || ![files isKindOfClass:NSArray.class]) return 2;
        NSMutableString *text = [NSMutableString string];
        for (NSString *file in files) {
            NSError *error = nil;
            NSString *part = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:&error];
            // A file that cannot be read as UTF-8 is an error, not an empty document; an empty file is an empty text.
            if (!part) { fprintf(stderr, "cannot read %s as UTF-8: %s\n", file.fileSystemRepresentation, error.localizedDescription.UTF8String); return 3; }
            [text appendString:(NSString *)part];
        }
        @autoreleasepool {
            if (withQueries)
                for (NSUInteger qi = 0; qi < sizeof queries / sizeof queries[0]; qi++)
                    @autoreleasepool { DocumentCase(name, text, qi, queries[qi]); }
            for (NSArray *entry in sets)
                @autoreleasepool { SetCase(name, text, entry[0], entry[1]); }
        }
    }
    return 0;
}

#pragma mark Random texts

static NSArray<NSString *> *pieces;
static NSString *RandText(NSUInteger max)
{
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = rnd((uint32_t)max + 1); i > 0; i--) [s appendString:pieces[rnd((uint32_t)pieces.count)]];
    return s;
}
static NSArray<NSValue *> *RandSel(NSString *s)
{
    NSMutableArray *a = [NSMutableArray array];
    NSUInteger at = rnd((uint32_t)s.length + 1);
    for (NSUInteger n = 1 + rnd(3); n > 0 && at <= s.length; n--) {
        NSUInteger len = rnd((uint32_t)(s.length - at) + 1);
        if (rnd(3) == 0) len = 0;
        [a addObject:[NSValue valueWithRange:NSMakeRange(at, len)]];
        at += len + 1 + rnd(3);
    }
    if (a.count > 1 && rnd(3) == 0) [a exchangeObjectAtIndex:0 withObjectAtIndex:1];
    return a;
}

static int Random(uint32_t seed, NSUInteger N)
{
    st = seed;
    unichar nel = 0x85;
    pieces = @[@"a", @"b", @"x", @"ab", @" ", @"-", @"_", @"\n", @"\r", @"\r\n", @" ", @" ", [NSString stringWithCharacters:&nel length:1], @"é", @"́", @"é", @"\U0001F600", @"\U00020BB7", @"あ", @"1", @"$", @"\\", @"(", @")", @"A", @"ａ", @"\t", @"cat", @"①", @"¥", @"字"];
    NSArray *regexes = @[@"a", @"x*", @"\\R", @"(a)(b)?", @"\\b", @"^", @"$", @"(?<=a)b", @"a|ab", @"\\w+", @".", @"(x)|(a)", @"\\s*", @"\\X", @"[ab]+", @"(", @"\\Ra", @"(?<n>a)", @"¥w+", @"(?x) a  b # c", @"\\p{Han}"];
    NSArray *plains = @[@"a", @"ab", @"cat", @"e", @"é", @"a b", @"-a", @"a-", @"\U00020BB7", @"x", @"\n", @"\r\n", @"A", @"1", @"́", @"¥"];
    NSArray *reps = @[@"", @"X", @"$0$0", @"\\n", @"$1|$2", @"\\0\\t\\\\n\\\"", @"\\-[\\&]", @"\\`", @"\\'", @"\r\n", @"a\nb", @"${n}\\g<n>", @"¥1¥0"];
    NSArray *les = @[[NSNull null], @"\n", @"\r\n", @"\r", @" "];
    for (NSUInteger k = 0; k < N; k++) @autoreleasepool {
        NSString *text = RandText(10);
        BOOL regex = rnd(2);
        TSRegexFindOptions opt = regex ? TSRegexFindRegularExpression : 0;
        if (rnd(2)) opt |= TSRegexFindAnchorsMatchLines;
        if (rnd(4) == 0) opt |= TSRegexFindIgnoreCase;
        if (rnd(4) == 0) opt |= TSRegexFindIgnoreEmptyMatches;
        if (rnd(4) == 0) opt |= TSRegexFindYenIsBackslash;
        if (regex && rnd(6) == 0) opt |= TSRegexFindAllowCommentsAndWhitespace;
        if (!regex && rnd(3) == 0) opt |= TSRegexFindWholeWord;
        if (!regex && rnd(5) == 0) opt |= TSRegexFindDelimitByWhitespace;
        if (!regex && rnd(6) == 0) opt |= TSRegexFindIgnoreDiacritics;
        if (!regex && rnd(6) == 0) opt |= TSRegexFindIgnoreWidth;
        if (rnd(3) == 0) opt |= TSRegexFindUnescapesReplacement;
        NSString *find = regex ? regexes[rnd((uint32_t)regexes.count)] : plains[rnd((uint32_t)plains.count)];
        if (!regex && text.length && rnd(3) == 0) {
            NSUInteger l = rnd((uint32_t)text.length);
            find = [text substringWithRange:[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(l, 1 + rnd((uint32_t)MIN(3, text.length - l)))]];
        }
        id le = les[rnd((uint32_t)les.count)];
        NSString *lineEnding = le == [NSNull null] ? nil : le;
        P(@"#R %u.%lu [%@] /%@/ %lx le=%@\n", seed, (unsigned long)k, Sh(text), Sh(find), (unsigned long)opt, lineEnding ? Sh(lineEnding) : @"-");
        NSError *err = nil;
        TSRegexFindPattern *pat = [[TSRegexFindPattern alloc] initWithFindString:find options:opt error:&err];
        if (!pat) { P(@" pattern error %ld\n", (long)err.code); continue; }
        for (int r = 0; r < 3; r++) {
            NSUInteger l = rnd((uint32_t)text.length + 1), len = rnd((uint32_t)(text.length - l) + 1);
            P(@" en%@:", NSStringFromRange(NSMakeRange(l, len)));
            [pat enumerateMatchesInString:text range:NSMakeRange(l, len) cancellation:nil usingBlock:^(NSRange m, NSTextCheckingResult *res, BOOL *stop) { P(@"%@", NSStringFromRange(m)); }];
            P(@"\n");
        }
        NSArray *sel = RandSel(text);
        BOOL inSel = rnd(2);
        SEARCH *s = [[SEARCH alloc] initWithString:text pattern:pat lineEnding:lineEnding selectedRanges:sel inSelection:inSel error:&err];
        P(@" sel %@ in=%d -> ", Rs(sel), inSel);
        if (!s) { P(@"error %ld %@\n", (long)err.code, err.localizedDescription); continue; }
        P(@"scope %@\n", Rs(s.SR));
        NSArray *all = [s FINDALL:nil];
        P(@" all %@\n", Rs(all));
        NSData *g = nil;
        NSArray *all2 = [s FINDALLG:&g cancellation:nil];
        P(@" g %@ %@\n", Rs(all2), g);
        [s enumerateMatchesWithCancellation:nil usingBlock:^(NSArray<NSValue *> *ranges, BOOL *stop) { P(@"[%@]", Rs(ranges)); }];
        P(@"\n");
        for (int f = 0; f < 2; f++) for (int a = 0; a < 2; a++) for (int w = 0; w < 2; w++) {
            BOOL d = NO;
            NSRange n = NEXT(s, all, f, a, w, &d);
            P(@" n%d%d%d=%@/%d", f, a, w, n.location == NSNotFound ? @"none" : NSStringFromRange(n), d);
        }
        P(@"\n");
        NSString *rep = reps[rnd((uint32_t)reps.count)];
        BOOL ogreKit = rnd(2);
        TSRegexReplacementTemplate *tpl = [[TSRegexReplacementTemplate alloc] initWithString:rep pattern:pat syntax:ogreKit ? TSRegexReplacementSyntaxOgreKit : TSRegexReplacementSyntaxICU];
        P(@" tpl %@ %@\n", ogreKit ? @"ogrekit" : @"icu", Sh(rep));
        TSRegexFindReplacement *one = [s REPSEL:tpl];
        P(@" one %@ %@\n", one ? NSStringFromRange(one.range) : @"nil", one ? Sh(one.string) : @"");
        P(@" whole %@\n", Rs([[[SEARCH alloc] initWithString:text pattern:pat lineEnding:lineEnding selectedRanges:sel inSelection:NO error:NULL] FINDALL:nil]));
        NSMutableArray *reports = [NSMutableArray array];
        TSRegexReplaceAllResult *res = [s REPALL:tpl cancellation:^BOOL { return NO; } progress:^(double fr, NSUInteger c) { [reports addObject:[NSString stringWithFormat:@"%.6f/%lu", fr, (unsigned long)c]]; }];
        P(@" ra n=%lu sel=%@ edits=%@ text=[%@] rep:", (unsigned long)res.numberOfMatches, Rs(res.selectedRanges), res.matchEdits, Sh(Applied(text, res.replacements)));
        for (TSRegexFindReplacement *r in res.replacements) P(@"%@=%@;", NSStringFromRange(r.range), Sh(r.string));
        P(@" prog %@\n", [reports componentsJoinedByString:@","]);
        for (NSUInteger q = 0; q <= text.length; q += 1 + rnd(3)) P(@"%lu>%lu ", (unsigned long)q, (unsigned long)[res locationByFollowingEdits:q]);
        P(@"\n");
    }
    for (NSUInteger k = 0; k < N / 4; k++) {
        NSString *t = RandText(8);
        id le = les[1 + rnd(4)];
        P(@"#E %u.%lu %@ %@\n -> %@\n", seed, (unsigned long)k, Sh(t), Sh(le), Sh(LE(t, le)));
    }
    NSArray *tp = @[@"a", @"b", @"\t", @"\t", @"\n", @"\r", @"\r\n", @"\v", @"\f", @" ", @" ", @" ", [NSString stringWithCharacters:&nel length:1]];
    for (NSUInteger k = 0; k < N / 4; k++) {
        NSMutableString *t = [NSMutableString string];
        for (NSUInteger j = rnd(12); j > 0; j--) [t appendString:tp[rnd((uint32_t)tp.count)]];
        TSRegexMultipleReplace *m = [[TSRegexMultipleReplace alloc] initWithTabSeparatedText:t];
        P(@"#T %u.%lu %@\n %lx %lx %ld:", seed, (unsigned long)k, Sh(t), (unsigned long)m.textualOptions, (unsigned long)m.regularExpressionOptions, (long)m.replacementSyntax);
        for (TSRegexReplacementRule *r in m.rules) P(@"[%@>%@ %d%d%d %@]", Sh(r.findString), Sh(r.replaceString), r.usesRegularExpression, r.ignoresCase, r.enabled, r.note);
        P(@"\n");
    }
    NSArray *vals = @[@YES, @NO, @1, @0, @"s", @"", [NSNull null], @[], @{}, @"x/y"];
    NSArray *keys = @[@"findString", @"replacementString", @"usesRegularExpression", @"ignoresCase", @"isEnabled", @"description", @"other"];
    for (NSUInteger k = 0; k < N / 4; k++) {
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        for (NSString *key in keys) {
            uint32_t c = rnd(14);
            if (c < 10) d[key] = vals[c];
            else if (c < 13 && ([key isEqual:@"findString"] || [key isEqual:@"replacementString"])) d[key] = @"q";
        }
        TSRegexReplacementRule *r = [[TSRegexReplacementRule alloc] initWithJSONObject:d];
        NSString *in = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:NULL] encoding:NSUTF8StringEncoding];
        NSString *back = r ? [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:r.JSONObject options:NSJSONWritingSortedKeys error:NULL] encoding:NSUTF8StringEncoding] : @"nil";
        P(@"#J %u.%lu %@\n -> %@", seed, (unsigned long)k, in, back);
        if (r) {
            TSRegexReplacementRule *r2 = [[TSRegexReplacementRule alloc] initWithJSONObject:r.JSONObject];
            P(@" eq %d %d", [r isEqual:r2], r.hash == r2.hash);
        }
        P(@"\n");
    }
    NSArray *up = @[@"\\", @"\\", @"0", @"t", @"n", @"r", @"\"", @"'", @"$", @"1", @"a", @"\U0001F600", @"{", @"}", @"x", @"¥"];
    for (NSUInteger k = 0; k < N; k++) {
        NSMutableString *t = [NSMutableString string];
        for (NSUInteger j = rnd(9); j > 0; j--) [t appendString:up[rnd((uint32_t)up.count)]];
        TSRegexReplacementSyntax syntax = rnd(2) ? TSRegexReplacementSyntaxOgreKit : TSRegexReplacementSyntaxICU;
        TSRegexFindOptions options = (rnd(2) ? TSRegexFindUnescapesReplacement : 0) | (rnd(2) ? TSRegexFindYenIsBackslash : 0);
        NSUInteger groups = rnd(3);
        P(@"#P %u.%lu %@ %ld %lx %lu\n ", seed, (unsigned long)k, Sh(t), (long)syntax, (unsigned long)options, (unsigned long)groups);
        [TSRegexReplacementTemplate enumeratePiecesOfString:t syntax:syntax options:options numberOfCaptureGroups:groups
                                                 usingBlock:^(TSRegexReplacementPieceKind kind, NSRange range, NSString *txt, NSUInteger group) { P(@"(%ld %@ %@ %lu)", (long)kind, NSStringFromRange(range), Sh(txt), (unsigned long)group); }];
        P(@"\n");
    }
    NSArray *rulePool = @[@[@"a", @"b", @NO], @[@"b", @"cc", @NO], @[@"(", @"", @YES], @[@"", @"z", @NO], @[@"(a)(b)?", @"$2$1\\n", @YES], @[@"\n", @" ", @NO], @[@"x*", @"-", @YES], @[@"\\R", @"|", @YES], @[@"e", @"E", @NO], @[@"^", @"> ", @YES], @[@"cat", @"dog", @NO], @[@"¥w", @"W", @YES]];
    for (NSUInteger k = 0; k < N; k++) @autoreleasepool {
        NSMutableArray *rules = [NSMutableArray array];
        for (NSUInteger j = rnd(5); j > 0; j--) {
            NSArray *p = rulePool[rnd((uint32_t)rulePool.count)];
            [rules addObject:[[TSRegexReplacementRule alloc] initWithFindString:p[0] replaceString:p[1] usesRegularExpression:[p[2] boolValue] ignoresCase:rnd(3) == 0 enabled:rnd(5) != 0 note:nil]];
        }
        TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:rules textualOptions:rnd(2) ? TSRegexFindWholeWord : 0
                                                            regularExpressionOptions:(rnd(2) ? TSRegexFindUnescapesReplacement : 0) | (rnd(2) ? TSRegexFindAnchorsMatchLines : 0) | (rnd(3) == 0 ? TSRegexFindIgnoreEmptyMatches : 0) | (rnd(3) == 0 ? TSRegexFindYenIsBackslash : 0)
                                                                   replacementSyntax:rnd(2)];
        NSString *text = RandText(10);
        NSArray *sel = RandSel(text);
        BOOL inSel = rnd(2);
        id le = les[rnd((uint32_t)les.count)];
        NSString *lineEnding = le == [NSNull null] ? nil : le;
        P(@"#S %u.%lu [%@] %@ %d le=%@ rules=%lu\n", seed, (unsigned long)k, Sh(text), Rs(sel), inSel, lineEnding ? Sh(lineEnding) : @"-", (unsigned long)rules.count);
        NSMutableArray *reports = [NSMutableArray array];
        TSRegexMultipleReplaceResult *r = [set applyToString:text selectedRanges:sel inSelection:inSel lineEnding:lineEnding cancellation:^BOOL { return NO; }
                                                     progress:^(NSUInteger i, NSUInteger c, double f) { [reports addObject:[NSString stringWithFormat:@"%lu/%lu/%.5f", (unsigned long)i, (unsigned long)c, f]]; }];
        NSMutableString *errs = [NSMutableString string];
        for (NSNumber *kk in [r.errors.allKeys sortedArrayUsingSelector:@selector(compare:)]) [errs appendFormat:@"%@:%ld ", kk, (long)r.errors[kk].code];
        P(@" -> [%@] %@ %@ %@ %@\n", Sh(r.string), Rs(r.selectedRanges), [r.counts componentsJoinedByString:@","], errs, [reports componentsJoinedByString:@","]);
        P(@" hl %@\n", Rs([set HL:text selectedRanges:sel inSelection:inSel lineEnding:lineEnding cancellation:nil]));
    }
    return 0;
}

/// Whole-word searches among halves of surrogate pairs. With a lone surrogate in the find string a case is #L, which may
/// differ only as the table of intended differences lists it; otherwise #W, which must not differ.
static int Surrogates(uint32_t seed, NSUInteger N)
{
    st = seed;
    unichar high = 0xD800, low = 0xDC00;
    NSArray<NSString *> *parts = @[@"a", @" ", @"-", @"\U00010000", @"\U00020BB7", [NSString stringWithCharacters:&high length:1], [NSString stringWithCharacters:&low length:1], @"́", @"x"];
    for (NSUInteger k = 0; k < N; k++) @autoreleasepool {
        NSMutableString *text = [NSMutableString string], *find = [NSMutableString string];
        for (NSUInteger i = 1 + rnd(8); i > 0; i--) [text appendString:parts[rnd((uint32_t)parts.count)]];
        for (NSUInteger i = 1 + rnd(2); i > 0; i--) [find appendString:parts[rnd((uint32_t)parts.count)]];
        BOOL lone = NO;
        for (NSUInteger i = 0; i < find.length; i++) {
            unichar c = [find characterAtIndex:i];
            BOOL pairedHigh = CFStringIsSurrogateHighCharacter(c) && i + 1 < find.length && CFStringIsSurrogateLowCharacter([find characterAtIndex:i + 1]);
            if (pairedHigh) { i++; continue; }
            if (CFStringIsSurrogateHighCharacter(c) || CFStringIsSurrogateLowCharacter(c)) lone = YES;
        }
        P(@"%@ %u.%lu [%@] /%@/\n", lone ? @"#L" : @"#W", seed, (unsigned long)k, Sh(text), Sh(find));
        TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:find options:TSRegexFindWholeWord error:NULL];
        if (!pattern) { P(@" no pattern\n"); continue; }
        SEARCH *s = [[SEARCH alloc] initWithString:text pattern:pattern lineEnding:nil selectedRanges:V(0, 0) inSelection:NO error:NULL];
        P(@" %@\n", Rs([s FINDALL:nil]));
    }
    return 0;
}

/// A whole decimal number from 0 to `largest`, or NO (the run is refused before it starts).
static BOOL Number(const char *text, unsigned long long largest, unsigned long long *number)
{
    char *end = NULL;
    errno = 0;
    if (!text[0] || text[0] == '-' || text[0] == '+' || text[0] == ' ') return NO;
    unsigned long long value = strtoull(text, &end, 10);
    if (errno || *end || value > largest) return NO;
    *number = value;
    return YES;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        output = stdout;
        if (argc < 2) return 2;
        NSString *mode = @(argv[1]);
        if ([mode isEqual:@"documents"] && argc == 5) return Documents(@(argv[2]), @(argv[3]), atoi(argv[4]) != 0);
        unsigned long long seed = 0, count = 0;
        if (([mode isEqual:@"random"] || [mode isEqual:@"surrogates"]) && argc == 4) {
            if (!Number(argv[2], UINT32_MAX, &seed) || !Number(argv[3], MAX_CASES, &count)) {
                fprintf(stderr, "seed 0…%u and cases 0…%u, not %s %s\n", UINT32_MAX, MAX_CASES, argv[2], argv[3]);
                return 2;
            }
            return [mode isEqual:@"random"] ? Random((uint32_t)seed, (NSUInteger)count) : Surrogates((uint32_t)seed, (NSUInteger)count);
        }
        return 2;
    }
}
'''

# Broken copies of the driver, built against both engines; each must make the comparison fail though the two agree.
DRIVER_MUTATIONS = {
    'the replacement templates of the random cases are left out': ('    for (NSUInteger k = 0; k < N; k++) {\n        NSMutableString *t = [NSMutableString string];\n        for (NSUInteger j = rnd(9);',
                                                                   '    for (NSUInteger k = 0; k < 0; k++) {\n        NSMutableString *t = [NSMutableString string];\n        for (NSUInteger j = rnd(9);'),
}

# Broken copies of the current engine; each must make the comparison fail.
MUTATIONS = {
    'Replace All keeps the selection where it was': ('TSRegexReplaceAllResult.m', '        before += inside;\n', ''),
    'an ASCII neighbour of a whole word reads the other way': ('TSRegexFindPattern.m', '            return outsideClass == TSWordClassOther;', '            return outsideClass == TSWordClassWord;'),
    'Find Previous keeps a selection it should pass': ('TSRegexSearch.m', '        return NSMaxRange(match) <= limit && !NSEqualRanges(match, selection);', '        return NSMaxRange(match) <= limit;'),
    # Changes only whole-word results for find strings with half of a surrogate pair, the #L cases: outside the table.
    'a match that starts with half of a pair is never a whole word': ('TSRegexFindPattern.m', '    BOOL firstIsWord = TSIsWordCodePoint(string, first);\n', '    if (first.length == 1 && CFStringIsSurrogateHighCharacter([string characterAtIndex:start])) return NO;\n    BOOL firstIsWord = TSIsWordCodePoint(string, first);\n'),
}


def compile_driver(tmp, sources, names, old, text=None):
    program = tmp / 'driver.m'
    program.write_text(text or PROGRAM, encoding='utf-8')
    binary = tmp / ('driver-old' if old else 'driver-new')
    command = ['xcrun', 'clang', '-O1', '-fobjc-arc', '-fmodules', '-mmacosx-version-min=14.6', '-w',
               *(['-DOLD'] if old else []), '-I', str(sources), *include_args(root), str(program),
               *(str(sources / (name + '.m')) for name in names), '-framework', 'Foundation', '-o', str(binary)]
    compiled = subprocess.run(command, capture_output=True, text=True)
    if compiled.returncode != 0:
        raise SystemExit(f'FAIL: the {"earlier" if old else "current"} engine does not build:\n{compiled.stderr[-3000:]}')
    return binary


def old_sources(tmp):
    """The engine of the base revision, taken out of git; only built, never read."""
    sources = tmp / 'old'
    sources.mkdir()
    for name in OLD_ENGINE:
        for ext in ('.h', '.m'):
            path = f'Sources/Find/{name}{ext}'
            data = subprocess.run(['git', 'show', f'{BASE}:{path}'], cwd=root, capture_output=True, check=True).stdout
            (sources / (name + ext)).write_bytes(data)
    for path in OLD_EXTRA_HEADERS:
        data = subprocess.run(['git', 'show', f'{BASE}:{path}'], cwd=root, capture_output=True, check=True).stdout
        (sources / Path(path).name).write_bytes(data)
    return sources


def new_sources(tmp, mutation=None):
    sources = tmp / 'new'
    sources.mkdir()
    for name in NEW_ENGINE:
        for ext in ('.h', '.m'):
            shutil.copy(FIND / (name + ext), sources / (name + ext))
    if mutation:
        name, old, new = mutation
        text = (sources / name).read_text(encoding='utf-8')
        if text.count(old) != 1:
            raise SystemExit(f'FAIL: the text to break is found {text.count(old)} times in {name}')
        (sources / name).write_text(text.replace(old, new), encoding='utf-8')
    return sources


def random_cases(seed_cases):
    """The cases of one random seed: each case of the first series, then the series of a quarter as many."""
    return 3 * seed_cases + 3 * (seed_cases // 4)


def bounded(largest, smallest=0):
    """An argument type: a whole number from `smallest` to `largest`, refused before anything starts."""
    def number(text):
        try:
            value = int(text)
        except ValueError:
            raise argparse.ArgumentTypeError(f'{text} is no whole number')
        if not smallest <= value <= largest:
            raise argparse.ArgumentTypeError(f'{value} is not from {smallest} to {largest}')
        return value
    return number


def regular_file_problem(path):
    """Why `path` is no file that can be opened at once (missing, a broken link, no regular file: a pipe would hang
    the reading), or None; links are followed."""
    try:
        mode = os.stat(path).st_mode
    except OSError as error:
        return f'{"a broken link" if os.path.islink(path) else "missing"} ({error.strerror})'
    if not stat.S_ISREG(mode):
        return 'no regular file'
    return None


def documents(extras, base=root):
    """The documents to compare, (name, files), and what keeps any of them from being read, (path, reason). The same list is checked
    and run. A problem: a bundled set or a document of the repository (under `base`) that is missing; a document given
    in `extras` that is missing, is a broken link or no regular file, cannot be read as UTF-8, or sits in a subfolder
    that cannot be listed."""
    listed, problems = [], []
    present = sorted(p.name for p in (base / SET_FOLDER).glob('*.json'))
    if present != sorted(SET_NAMES):
        problems.append((str(base / SET_FOLDER), f'the sets are {present}, not {sorted(SET_NAMES)}'))
    # The sets are read before any run: a pipe in their place must not be opened.
    for name in SET_NAMES:
        problem = regular_file_problem(base / SET_FOLDER / name)
        if problem:
            problems.append((str(base / SET_FOLDER / name), problem))
    for name, paths in DOCUMENTS:
        if not paths:
            problems.append((name, 'no files listed'))
        for p in paths:
            problem = regular_file_problem(base / p)
            if problem:
                problems.append((str(base / p), problem))
        listed.append((name, [str(base / p) for p in paths]))

    def readable(path):
        problem = regular_file_problem(path)
        if problem:
            problems.append((str(path), problem))
            return False
        try:
            path.read_bytes().decode('utf-8')
            return True
        except (OSError, UnicodeDecodeError) as error:
            problems.append((str(path), str(error)))
            return False

    for extra in extras:
        # A relative path is taken from the folder the test started in. An empty one is no path at all: as a path it
        # would name that folder and bring in whatever documents happen to lie there.
        if extra == '':
            problems.append(('(empty)', 'an empty path names no document'))
            continue
        # A path ending in a slash names a folder; Path would drop the slash and take a file of that name instead.
        if extra.endswith(os.sep) and not os.path.isdir(extra):
            problems.append((extra, 'no folder'))
            continue
        path = Path(extra).absolute()
        if path.is_dir():
            # Only the kinds of files compared are looked at; a link counts by its own name, so a broken one is found.
            found = []
            def unlisted(error):
                problems.append((str(error.filename), f'cannot be listed ({error.strerror})'))
            for folder, _, names in os.walk(path, onerror=unlisted):
                found.extend(Path(folder) / n for n in names if Path(n).suffix in DOCUMENT_SUFFIXES)
            files = sorted(found)
        else:
            files = [path]
        for f in files:
            if readable(f):
                listed.append((f'extra:{f.name}', [str(f)]))
    return listed, problems


def check_missing_documents_fail():
    """A help page or a subfolder of the split sample that is gone must fail the test, though what is left would still
    make a document: the expected files come from git, not from the folder. Checked on an empty copy of the tree."""
    help_pages = dict(DOCUMENTS)['Japanese help pages']
    chapters = [p for p in dict(DOCUMENTS)['Japanese split sample'] if p.startswith(SPLIT_SUBFOLDER + '/')]
    if not help_pages or not chapters:
        return ['the help pages or the chapters of the split sample are not listed']
    failures = []
    pipe = f'{SET_FOLDER}/{SET_NAMES[0]}'
    for gone in ([help_pages[len(help_pages) // 2]], chapters, [pipe]):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            (base / SET_FOLDER).mkdir(parents=True, exist_ok=True)
            for name in SET_NAMES:
                if f'{SET_FOLDER}/{name}' == pipe and gone == [pipe]:
                    os.mkfifo(base / SET_FOLDER / name) # a set no one writes: it must not be opened
                else:
                    (base / SET_FOLDER / name).write_text('{}', encoding='utf-8')
            for _, paths in DOCUMENTS:
                for p in paths:
                    if p not in gone:
                        (base / p).parent.mkdir(parents=True, exist_ok=True)
                        (base / p).write_text('', encoding='utf-8')
            _, problems = documents([], base)
            # Only what is said about this copy counts.
            found = sorted(str(Path(path).relative_to(base)) for path, _ in problems if Path(path).is_relative_to(base))
            if found != sorted(gone):
                failures.append(f'{gone[:2]} gone or no file gave {found}')
    return failures


def check_special_files_fail():
    """A pipe and a broken link with a document's name in a folder given with --documents fail the test, the pipe
    without being opened (opening it would wait for a writer)."""
    with tempfile.TemporaryDirectory() as directory:
        folder = Path(directory)
        (folder / 'chapter.tex').write_text('x', encoding='utf-8')
        os.mkfifo(folder / 'stream.tex')
        os.symlink(folder / 'nowhere.tex', folder / 'lost.tex')
        listed, problems = documents([str(folder)])
        names = sorted(Path(path).name for path, _ in problems if Path(path).parent == folder)
        if [n for n, _ in listed if n.startswith('extra:')] != ['extra:chapter.tex'] or names != ['lost.tex', 'stream.tex']:
            return [f'a pipe and a broken link gave {problems}']
    return []


def check_driver_inputs(binary, tmp):
    """The driver stops with an error, naming the file, on a set that is missing or cannot be read as a set; finds the
    sets in a folder whose path holds a line break as anywhere else."""
    failures = []
    work = tmp / f'inputs-{binary.name}'
    work.mkdir()
    document = work / 'document.json'
    (work / 'text.tex').write_text(SHORT_DOCUMENT_LINE * 20, encoding='utf-8')
    write_list(document, 'x', [str(work / 'text.tex')])
    invalid = work / 'invalid-set.json'
    invalid.write_text('{"replacements":[],"settings":"invalid"}', encoding='utf-8')

    def run(sets, documents=document):
        return subprocess.run([str(binary), 'documents', str(documents), str(sets), '1'], capture_output=True, timeout=600)

    for bad in (work / 'missing-set.json', invalid):
        write_sets(work / 'bad-sets.json', [bad])
        result = run(work / 'bad-sets.json')
        if result.returncode == 0 or bad.name not in result.stderr.decode(errors='replace'):
            failures.append(f'{binary.name} took the set {bad.name} (exit {result.returncode})')
    write_sets(work / 'sets.json', SETS)
    usual = run(work / 'sets.json')
    folder = work / 'sets\nwith a line break'
    folder.mkdir()
    for path in SETS:
        shutil.copy(path, folder / path.name)
    write_sets(work / 'odd-sets.json', [folder / path.name for path in SETS])
    odd = run(work / 'odd-sets.json')
    if usual.returncode != 0 or len(blocks(usual.stdout.decode())) != QUERY_COUNT + SELECTIONS_PER_SET * len(SETS) or odd.stdout != usual.stdout:
        failures.append(f'{binary.name} read the sets in a folder with a line break otherwise (exit {usual.returncode}, {odd.returncode})')
    return failures


def check_relative_documents(binary, tmp):
    """A folder and a file given with --documents by relative paths are the ones under the folder the test started in,
    though the lists lie elsewhere, next to a file of the same name the test made: the driver gives the same output as
    for their absolute paths."""
    failures = []
    work = tmp / f'relative-{binary.name}'
    started = work / 'started'
    lists = work / 'lists'
    for folder, repeat in ((started, 20), (lists, 7)):
        (folder / 'examples').mkdir(parents=True)
        (folder / 'examples' / 'chapter.tex').write_text(SHORT_DOCUMENT_LINE * repeat, encoding='utf-8')
        (folder / f'short-{SHORT_DOCUMENT_LENGTHS[-1]}.tex').write_text(SHORT_DOCUMENT_LINE * (repeat + 3), encoding='utf-8')
    write_sets(lists / 'sets.json', [])
    here = os.getcwd()
    for given in ('examples', f'short-{SHORT_DOCUMENT_LENGTHS[-1]}.tex'):
        try:
            os.chdir(started)
            relative, problems = documents([given])
        finally:
            os.chdir(here)
        absolute, _ = documents([str(started / given)])
        outputs = []
        for kind, listed in (('relative', relative), ('absolute', absolute)):
            listed = [document for document in listed if document[0].startswith('extra:')]
            if len(listed) != 1:
                failures.append(f'{given} given as {kind} made {len(listed)} documents')
                break
            write_list(lists / f'{kind}.json', *listed[0])
            outputs.append(subprocess.run([str(binary), 'documents', str(lists / f'{kind}.json'), str(lists / 'sets.json'), '1'],
                                          capture_output=True, timeout=600))
        else:
            if problems or any(o.returncode != 0 for o in outputs) or outputs[0].stdout != outputs[1].stdout:
                failures.append(f'{binary.name} read {given} given by a relative path as another file '
                                f'(exit {outputs[0].returncode}, {outputs[1].returncode}; {problems})')
    return failures


def write_sets(path, sets):
    """The driver's list of sets: a JSON array of paths, line breaks and all."""
    path.write_text(json.dumps([str(p) for p in sets], ensure_ascii=False), encoding='utf-8')


def write_list(path, name, files):
    """The driver's list of one document: names and paths as they are, tabs and all."""
    path.write_text(json.dumps([{'name': name, 'files': [str(f) for f in files]}], ensure_ascii=False), encoding='utf-8')


def jobs(tmp, args, listed):
    """The runs of the driver, (label, arguments, cases expected or None), for the documents of `documents`."""
    listed = list(listed)
    for length in SHORT_DOCUMENT_LENGTHS:
        short = tmp / f'short-{length}.tex'
        short.write_text((SHORT_DOCUMENT_LINE * (length // len(SHORT_DOCUMENT_LINE) + 1))[:length], encoding='utf-8')
        listed.append((f'short document of {length} characters', [str(short)]))
    # The same short document again, in files whose names hold a tab, and a line break followed by "#": the same cases.
    for label, file_name in ODD_NAMES:
        shutil.copy(tmp / f'short-{SHORT_DOCUMENT_LENGTHS[-1]}.tex', tmp / file_name)
        listed.append((label, [str(tmp / file_name)]))
    # A text made of the strings of the bundled sets: every rule finds something in it.
    corpus = tmp / 'set-strings.txt'
    corpus_lines = []
    for path in SETS:
        for rule in json.loads(path.read_text(encoding='utf-8')).get('replacements', []):
            corpus_lines.append(f"{rule.get('findString', '')} x {rule.get('replacementString', '')}")
    corpus.write_text('\n'.join(corpus_lines) + '\n', encoding='utf-8')
    listed.append(('strings of the bundled sets', [str(corpus)]))
    # The manual is long: the sets run on its first part only, the queries on all of it.
    sets_file = tmp / 'sets.json'
    write_sets(sets_file, SETS)
    set_cases = SELECTIONS_PER_SET * len(SET_NAMES)
    manual = root / 'DocumentSources/Manual Source/Manual.tex'
    runs = []
    for name, files in listed:
        single = tmp / f'doc-{len(runs)}.json'
        write_list(single, name, files)
        if name == 'Manual.tex':
            runs.append((f'document {name} (queries)', ['documents', str(single), str(tmp / 'nosets.json'), '1'], QUERY_COUNT))
            head = tmp / 'manual-head.tex'
            head.write_text(manual.read_text(encoding='utf-8')[:60000], encoding='utf-8')
            part = tmp / f'doc-{len(runs)}-head.json'
            write_list(part, 'Manual.tex (first 60000 characters)', [str(head)])
            runs.append((f'document {name} (sets)', ['documents', str(part), str(sets_file), '0'], set_cases))
        else:
            runs.append((f'document {name}', ['documents', str(single), str(sets_file), '1'], QUERY_COUNT + set_cases))
    write_sets(tmp / 'nosets.json', [])
    for seed in range(1, args.seeds + 1):
        runs.append((f'random seed {seed}', ['random', str(seed), str(args.cases)], random_cases(args.cases)))
    runs.append((SURROGATES_RUN, ['surrogates', '1', str(SURROGATE_CASES)], SURROGATE_CASES))
    return runs


def blocks(text):
    """The cases of an output: header line → the lines after it."""
    cases, header, body = [], None, []
    for line in text.split('\n'):
        if line.startswith('#'):
            if header is not None:
                cases.append((header, body))
            header, body = line, []
        elif header is not None:
            body.append(line)
    if header is not None:
        cases.append((header, body))
    return cases


def compare(runs, old_binary, new_binary, workers, quiet=False):
    """Runs both drivers; gives the number of cases, the differences that are not listed, the listed ones seen, and for
    each run a digest of the current engine's output. A run that does not give the cases expected of it fails."""
    table = intended_table()
    end_table = replace_table()
    ran = set()
    seen = set()
    seen_end = set()
    def run(job):
        label, arguments, _ = job
        outputs = []
        for binary in (old_binary, new_binary):
            result = subprocess.run([str(binary), *arguments], capture_output=True, timeout=1800)
            if result.returncode != 0:
                return label, None, f'{binary.name} exited with {result.returncode}: {result.stderr.decode(errors="replace")[-500:]}'
            outputs.append(result.stdout.decode('utf-8', errors='replace'))
        return label, outputs, ''

    cases = 0
    unexpected = []
    digests = {}
    expected = {label: count for label, _, count in runs}
    with concurrent.futures.ThreadPoolExecutor(workers) as pool:
        for label, outputs, error in pool.map(run, runs):
            if outputs is None:
                unexpected.append((label, '(the run failed)', error, ''))
                continue
            old_cases, new_cases = blocks(outputs[0]), blocks(outputs[1])
            cases += len(old_cases)
            digests[label] = hashlib.sha256(outputs[1].encode('utf-8')).hexdigest()
            if expected[label] is not None and len(old_cases) != expected[label]:
                unexpected.append((label, '(not the cases expected)', f'{expected[label]} cases expected', f'{len(old_cases)} cases'))
            if [h for h, _ in old_cases] != [h for h, _ in new_cases]:
                unexpected.append((label, '(the cases themselves differ)', f'{len(old_cases)} cases', f'{len(new_cases)} cases'))
                continue
            for (header, old_body), (_, new_body) in zip(old_cases, new_cases):
                ran.add((label, header))
                if old_body == new_body:
                    continue
                key = (header, tuple(old_body), tuple(new_body))
                if label == SURROGATES_RUN and key in table:
                    seen.add(key)
                    continue
                if (label, *key) in end_table:
                    seen_end.add((label, *key))
                    continue
                first = next(i for i in range(max(len(old_body), len(new_body)))
                             if i >= len(old_body) or i >= len(new_body) or old_body[i] != new_body[i])
                old_line = old_body[first] if first < len(old_body) else '(nothing)'
                new_line = new_body[first] if first < len(new_body) else '(nothing)'
                unexpected.append((label, header, old_line, new_line))
            if not quiet:
                print(f'  {label}: {len(old_cases)} cases', flush=True)
    if any(label == SURROGATES_RUN for label, _, _ in runs):
        for key in table.keys() - seen:
            unexpected.append((SURROGATES_RUN, key[0], 'listed as intended: ' + ' | '.join(key[1]), 'but now: no difference or another one'))
    # A listed difference that is gone fails only where its case ran: fewer cases leave out some of them.
    for key in end_table.keys() - seen_end:
        if (key[0], key[1]) in ran:
            unexpected.append((key[0], key[1], 'listed as intended: ' + next(l for l in key[2] if l.startswith(' one ')), 'but now: no difference or another one'))
    return cases, unexpected, {'#L': len(seen), **{kind: sum(1 for key in seen_end if end_table[key]['kind'] == kind) for kind in REPLACE_REASONS}}, digests


def arguments():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--seeds', type=bounded(MAX_SEEDS), default=12)
    parser.add_argument('--cases', type=bounded(MAX_CASES), default=3000, help=f'random cases per seed (0 to {MAX_CASES})')
    parser.add_argument('--documents', nargs='*', action='extend', default=[], help='more documents or folders of them (UTF-8; the test fails on any it cannot read)')
    parser.add_argument('--workers', type=bounded(256, 1), default=6)
    return parser


def check_document_arguments():
    """--documents given more than once adds them all; an empty path, or a file named with a final slash, fails; --workers is at least 1."""
    failures = []
    with tempfile.TemporaryDirectory() as folder:
        first, last = Path(folder) / 'first.tex', Path(folder) / 'last.tex'
        first.write_text('first', encoding='utf-8')
        last.write_text('last', encoding='utf-8')
        args = arguments().parse_args(['--documents', str(first), '--documents', str(last)])
        listed, problems = documents(args.documents)
        extra = [paths[0] for name, paths in listed if name.startswith('extra:')]
        if problems or extra != [str(first), str(last)]:
            failures.append(f'--documents twice gives {extra} {problems}')
        args = arguments().parse_args(['--documents', str(Path(folder) / 'missing.tex'), '--documents', str(last)])
        if not documents(args.documents)[1]:
            failures.append('a missing document before another --documents is not found')
        # From a folder with a readable document of its own: an empty path taken as that folder would list it.
        started = os.getcwd()
        try:
            os.chdir(folder)
            listed, problems = documents([''])
        finally:
            os.chdir(started)
        extra = [name for name, _ in listed if name.startswith('extra:')]
        if extra or problems != [('(empty)', 'an empty path names no document')]:
            failures.append(f'an empty path gives {extra} {problems}')
        listed, problems = documents([str(first) + os.sep])
        if [name for name, _ in listed if name.startswith('extra:')] or problems != [(str(first) + os.sep, 'no folder')]:
            failures.append('a file named with a final slash is taken as a document')
        listed, problems = documents([folder + os.sep])
        if problems or len([name for name, _ in listed if name.startswith('extra:')]) != 2:
            failures.append(f'a folder named with a final slash gives {listed[-2:]} {problems}')
        for workers, fine in (('0', False), ('-1', False), ('1', True)):
            # A refused value is meant here: its message is kept, not printed as if the run had been given it.
            told = io.StringIO()
            try:
                with contextlib.redirect_stderr(told):
                    arguments().parse_args(['--workers', workers])
                taken, code = True, None
            except SystemExit as stop:
                taken, code = False, stop.code
            if not taken and (code != 2 or f'{workers} is not from 1 to' not in told.getvalue()):
                failures.append(f'--workers {workers} is refused with {code}, not 2 and why')
            if taken != fine:
                failures.append(f'--workers {workers} is {"taken" if taken else "refused"}')
    return failures


def main():
    args = arguments().parse_args()
    listed, problems = documents(args.documents)
    if problems:
        for path, reason in problems:
            print(f'FAIL: cannot read {path}: {reason}')
        return 1
    checks = [f'the check of missing documents: {failure}' for failure in check_missing_documents_fail()]
    checks += [f'the check of special files: {failure}' for failure in check_special_files_fail()]
    checks += [f'the check of document arguments: {failure}' for failure in check_document_arguments()]
    if checks:
        for failure in checks:
            print(f'FAIL: {failure}')
        return 1
    started = time.time()
    tmp = Path(tempfile.mkdtemp(prefix='find-engine-'))
    status = 1
    try:
        status = compare_all(tmp, args, listed, started)
    finally:
        # The drivers and their inputs stay after a failure, to look into it.
        if status == 0:
            shutil.rmtree(tmp)
        else:
            print(f'the drivers and their inputs are kept in {tmp}')
    return status


def compare_all(tmp, args, listed, started):
    """Builds the two drivers in `tmp`, checks them, compares them and runs the mutations: 0 when all goes well."""
    old_binary = compile_driver(tmp, old_sources(tmp), OLD_ENGINE, True)
    new_binary = compile_driver(tmp, new_sources(tmp), NEW_ENGINE, False)
    runs = jobs(tmp, args, listed)
    bad_inputs = check_driver_inputs(old_binary, tmp) + check_driver_inputs(new_binary, tmp)
    bad_inputs += check_relative_documents(old_binary, tmp) + check_relative_documents(new_binary, tmp)
    if bad_inputs:
        for failure in bad_inputs:
            print(f'FAIL: {failure}')
        return 1
    cases, unexpected, allowed, digests = compare(runs, old_binary, new_binary, args.workers)
    usual = digests.get(f'document short document of {SHORT_DOCUMENT_LENGTHS[-1]} characters')
    for label, _ in ODD_NAMES:
        if usual is None or digests.get(f'document {label}') != usual:
            unexpected.append((f'document {label}', '(the same document under another name)', 'the same output expected', 'another output'))
    if allowed['#L']:
        print(f'intended: {allowed["#L"]} listed cases of #L ({INTENDED_TABLE.name}): {INTENDED_REASON}')
    for kind, reason in REPLACE_REASONS.items():
        if allowed[kind]:
            print(f'intended: {allowed[kind]} listed cases of Replace, {kind} ({REPLACE_TABLE.name}): {reason}')
    if unexpected:
        for label, header, old_line, new_line in unexpected[:10]:
            print(f'FAIL: {label}: {header[:300]}\n    earlier: {old_line[:300]}\n    current: {new_line[:300]}')
        print(f'FAIL: {len(unexpected)} of {cases} cases differ from the engine of {BASE}')
        return 1
    print(f'PASS: {cases} cases in {len(runs)} runs give the same results as the engine of {BASE} '
          f'({sum(allowed.values())} intended differences, {time.time() - started:.0f} s)')
    if not args.mutations:
        return 0
    # The mutations run on a smaller share of the inputs: the documents and two seeds.
    survived = []
    small = argparse.Namespace(**{**vars(args), 'seeds': 2})
    for label, mutation in MUTATIONS.items():
        mtmp = tmp / ('m-' + str(abs(hash(label))))
        mtmp.mkdir()
        mutated = compile_driver(mtmp, new_sources(mtmp, mutation), NEW_ENGINE, False)
        _, broken, _, _ = compare(jobs(mtmp, small, listed), old_binary, mutated, args.workers, quiet=True)
        print(f"{'caught' if broken else 'SURVIVED'}: {label}" + (f' ({len(broken)} cases differ)' if broken else ''))
        if not broken:
            survived.append(label)
    for label, (old, new) in DRIVER_MUTATIONS.items():
        if PROGRAM.count(old) != 1:
            raise SystemExit(f'FAIL: the text to break is found {PROGRAM.count(old)} times in the driver')
        dtmp = tmp / ('d-' + str(abs(hash(label))))
        (dtmp / 'old').mkdir(parents=True)
        (dtmp / 'new').mkdir()
        text = PROGRAM.replace(old, new)
        both = (compile_driver(dtmp / 'old', old_sources(dtmp / 'old'), OLD_ENGINE, True, text),
                compile_driver(dtmp / 'new', new_sources(dtmp / 'new'), NEW_ENGINE, False, text))
        few = argparse.Namespace(**{**vars(args), 'seeds': 1, 'cases': 8})
        randoms = [run for run in jobs(dtmp, few, []) if run[0].startswith('random')]
        _, broken, _, _ = compare(randoms, *both, args.workers, quiet=True)
        print(f"{'caught' if broken else 'SURVIVED'}: {label}")
        if not broken:
            survived.append(label)
    if survived:
        print(f'FAIL: {len(survived)} mutations survived')
        return 1
    print(f'PASS: all {len(MUTATIONS) + len(DRIVER_MUTATIONS)} mutations caught')
    return 0


if __name__ == '__main__':
    sys.exit(main())
