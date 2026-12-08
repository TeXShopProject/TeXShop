// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The options of one search. A plain option set, so that it becomes an OptionSet in Swift.
typedef NS_OPTIONS(NSUInteger, TSRegexFindOptions) {
    /// The find string is an ICU regular expression; otherwise it is plain text.
    TSRegexFindRegularExpression        = 1 << 0,
    TSRegexFindIgnoreCase               = 1 << 1,
    /// Regular expression: `.` also matches line separators.
    TSRegexFindDotMatchesLineSeparators = 1 << 2,
    /// Regular expression: `^` and `$` match at every line, as in Ruby. Without it they match only at the ends of the text.
    TSRegexFindAnchorsMatchLines        = 1 << 3,
    /// Regular expression: whitespace and `#` comments in the pattern are ignored.
    TSRegexFindAllowCommentsAndWhitespace = 1 << 4,
    /// Regular expression: `\b` follows the Unicode word boundaries.
    TSRegexFindUnicodeWordBoundaries    = 1 << 5,
    /// Empty matches are not reported.
    TSRegexFindIgnoreEmptyMatches       = 1 << 6,
    /// Plain text: a match must not continue a word on either side.
    TSRegexFindWholeWord                = 1 << 7,
    /// Plain text: the find string is a list of words separated by whitespace; any of them matches.
    TSRegexFindDelimitByWhitespace      = 1 << 8,
    /// Plain text: a and ä match each other.
    TSRegexFindIgnoreDiacritics         = 1 << 9,
    /// Plain text: full-width and half-width forms match each other.
    TSRegexFindIgnoreWidth              = 1 << 10,
    /// Plain text: compare characters exactly, without canonical equivalence.
    TSRegexFindLiteral                  = 1 << 11,
    /// A yen sign (U+00A5) typed in the find or replacement string stands for a backslash.
    TSRegexFindYenIsBackslash           = 1 << 12,
    /// ICU replacement syntax: \0 \t \n \r \" \' in the replacement string become NUL, tab, line feed, carriage return
    /// and quotes before the template is read, as CotEditor's "Unescape replacement text" does.
    TSRegexFindUnescapesReplacement     = 1 << 13,
    /// Regular expression: the find string is matched as it is written; the replacement string is still read as
    /// a template ("Treat the pattern in the find field literally").
    TSRegexFindIgnoreMetacharacters     = 1 << 14,
    /// Regular expression: only LF ends a line for `.`, `^` and `$`.
    TSRegexFindUseUnixLineSeparators    = 1 << 15,
} NS_SWIFT_NAME(RegexFindOptions);

/// The options that decide what matches, in the kind of search they choose: those of regular expressions or those
/// of plain text (each kind keeps the other's for later), with the case and the yen sign in both. The options that
/// only change how the replacement string is read are left out.
static inline TSRegexFindOptions TSRegexFindMatchingOptions(TSRegexFindOptions options)
{
    TSRegexFindOptions both = TSRegexFindRegularExpression | TSRegexFindIgnoreCase | TSRegexFindYenIsBackslash;
    TSRegexFindOptions regex = TSRegexFindDotMatchesLineSeparators | TSRegexFindAnchorsMatchLines | TSRegexFindAllowCommentsAndWhitespace
                             | TSRegexFindUnicodeWordBoundaries | TSRegexFindIgnoreMetacharacters | TSRegexFindUseUnixLineSeparators
                             | TSRegexFindIgnoreEmptyMatches;
    TSRegexFindOptions text = TSRegexFindWholeWord | TSRegexFindDelimitByWhitespace | TSRegexFindIgnoreDiacritics
                            | TSRegexFindIgnoreWidth | TSRegexFindLiteral;
    return options & (both | ((options & TSRegexFindRegularExpression) ? regex : text));
}

/// The options used when nothing has been chosen yet, as in CotEditor: anchors match lines and the replacement
/// string is unescaped; and, for TeX on Japanese keyboards, a yen sign stands for a backslash.
FOUNDATION_EXPORT const TSRegexFindOptions TSRegexFindDefaultOptions NS_SWIFT_NAME(RegexFindOptions.default);

/// Errors of the find engine.
FOUNDATION_EXPORT NSErrorDomain const TSRegexFindErrorDomain;

typedef NS_ERROR_ENUM(TSRegexFindErrorDomain, TSRegexFindError) {
    TSRegexFindErrorEmptyFindString = 1,
    TSRegexFindErrorInvalidPattern  = 2,
    TSRegexFindErrorEmptySelection  = 3,
    /// A multiple replacement definition that cannot be read.
    TSRegexFindErrorInvalidDefinition = 4,
} NS_SWIFT_NAME(RegexFindError);

NS_ASSUME_NONNULL_END
