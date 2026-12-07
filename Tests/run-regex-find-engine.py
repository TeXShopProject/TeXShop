#!/usr/bin/env python3
"""The engine of the Advanced Find panel (Sources/Find), compiled and run on its own, and its OgreKit
replacement syntax compared with OgreKit itself (Frameworks/OgreKit.framework); nothing is displayed.

--mutations breaks one rule at a time in a copy of the sources and checks that the test notices."""
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
find_dir = root / 'Sources/Find'
frameworks = root / 'Frameworks'

MUTATIONS = {
    'yen signs are kept': ('TSRegexFindPattern.m', 'if (!(options & TSRegexFindYenIsBackslash) ||', 'if (YES ||'),
    'escaped digits are text': ('TSRegexReplacementTemplate.m', 'if (TSIsDigit(n)) {', 'if (NO) {'),
    'OgreKit text before the match is dropped': ('TSRegexReplacementTemplate.m', '                [output appendString:[string substringToIndex:matchRange.location]];\n', ''),
    'OgreKit surrogate escapes are joined': ('TSRegexReplacementTemplate.m', 'if (value <= 0xFFFF) //', 'if (value <= 0xD7FF) //'),
    'ICU reads one digit only': ('TSRegexReplacementTemplate.m', '        for (NSUInteger n = groups; n >= 10; n /= 10)\n            maxDigits++;\n', '        ;\n'),
    'ICU reads every digit': ('TSRegexReplacementTemplate.m', 'digits < maxDigits && ', ''),
    'ICU keeps a lone backslash': ('TSRegexReplacementTemplate.m', '                block(TSRegexReplacementPieceTrailingBackslash, NSMakeRange(i, 1), @"", 0);\n                break;\n            }\n            // The escaped', '                block(TSRegexReplacementPieceText, NSMakeRange(i, 1), @"\\\\", 0);\n                break;\n            }\n            // The escaped'),
    'the syntax is ignored': ('TSRegexReplacementTemplate.m', 'syntax == TSRegexReplacementSyntaxOgreKit ?', 'NO ?'),
    'named groups are ignored': ('TSRegexReplacementTemplate.m', 'if (result && [self.groupNames containsObject:token.text])', 'if (NO)'),
    'whole words are not checked': ('TSRegexFindPattern.m', 'if (wholeWord && ![self isWholeWordMatch:found inString:string]) {', 'if (NO) {'),
    'empty matches are kept': ('TSRegexFindPattern.m', 'if (match.length == 0 && skipsEmpty)', 'if (NO)'),
    'Replace searches the selection alone': ('TSRegexSearch.m', 'NSArray<NSValue *> *_Nullable matches = wholeTextMatches(anchored && selection.length > 0);', 'NSArray<NSValue *> *_Nullable matches = nil; (void)wholeTextMatches;'),
    'the matches of the whole text are always needed': ('TSRegexSearch.m', 'wholeTextMatches(anchored && selection.length > 0)', 'wholeTextMatches(YES)'),
    'a \\G match is taken without the match before it': ('TSRegexSearch.m', 'searchedFrom:earlier.location firstFinding:earlier result:result]', 'searchedFrom:earlier.location firstFinding:NSMakeRange(NSNotFound, 0) result:result]'),
    'a match at the end is searched from an empty range': ('TSRegexSearch.m', '        if (from == string.length && from > 0)\n            from = [string rangeOfComposedCharacterSequenceAtIndex:from - 1].location;\n', ''),
    '\\- of Replace starts at the selection': ('TSRegexSearch.m', 'previousEnd = index > 0 ? NSMaxRange(((NSArray<NSValue *> *)matches)[index - 1].rangeValue) : 0;', 'previousEnd = selection.location;'),
    'a caret is replaced without the whole text': ('TSRegexSearch.m', 'if (match.location == NSNotFound && selection.length > 0) {', 'if (match.location == NSNotFound) {'),
    'the whole text is asked for at any caret': ('TSRegexSearch.m', '    if (selection.length == 0 && !(self.pattern.isRegularExpression && !(self.pattern.options & TSRegexFindIgnoreEmptyMatches)))\n        return nil;\n', ''),
    'an emptied selection makes a skipped rule': ('TSRegexMultipleReplace.m', 'if (error && !emptied)', 'if (error)'),
    'search does not wrap': ('TSRegexSearch.m', '    if (!wrapAround || matches.count == 0)\n', '    if (matches.count == 0)\n'),
    'no memory gives an empty text': ('TSRegexReplaceAllResult.m', '    if (!buffer) {\n        if (error)\n            *error = TSNoMemoryError();\n        return nil;\n    }', '    if (!buffer)\n        return @"";'),
    'a rule that changes no character copies the text': ('TSRegexReplaceAllResult.m', '    if (change == TSRegexRangeKept)\n        return self.originalString;\n', ''),
    'characters of the same length count as unchanged': ('TSRegexReplaceAllResult.m', 'TSCompareUnits(before, splice.location, after, splice.textStart, splice.length, isCancelled, units)', 'TSCompareUnits(before, splice.location, before, splice.location, splice.length, isCancelled, units)'),
    'a kept stretch in its place is read': ('TSRegexReplaceAllResult.m', '        if (read != compared) {', '        if (YES) {'),
    'the units compared are counted afresh for each match': ('TSRegexReplaceAllResult.m', '    NSUInteger done = 0;\n    while (done < length) {\n        NSUInteger stretch', '    NSUInteger done = 0;\n    *units = 0;\n    while (done < length) {\n        NSUInteger stretch'),
    'a long comparison is not asked about': ('TSRegexReplaceAllResult.m', '        if (*units % TSUnitsBetweenQuestions == 0 && TSAskNow(isCancelled))', '        if (NO)'),
    'replacements that make up for each other copy the text': ('TSRegexReplaceAllResult.m', '    if (delta != 0)\n        return TSRegexRangeChanged;\n', '    return TSRegexRangeChanged;\n'),
    'made-up ranges are not compared': ('TSRegexReplaceAllResult.m', 'TSRegexRangeChange put = TSCompareUnits(after, splice.textStart, before, compared, splice.textLength, isCancelled, units);', 'TSRegexRangeChange put = TSRegexRangeKept;'),
    'a cancel at the full bar still builds the result': ('TSRegexSearch.m', '    if (isCancelled && isCancelled())\n        return nil;\n    return edits;', '    return edits;'),
    'the memory is taken after a cancel': ('TSRegexReplaceAllResult.m', '    if (TSAskNow(isCancelled))\n        return nil;\n    unichar *buffer', '    unichar *buffer'),
    'long walks over the edits are not asked about': ('TSRegexReplaceAllResult.m', '    return ++*steps % TSEditsBetweenQuestions == 0 && TSAskNow(isCancelled);', '    return NO;'),
    'an unfinished text keeps its memory': ('TSRegexReplaceAllResult.m', '            TSRegexEditListFree(buffer);\n', ''),
    'the last rule is handed on after a cancel': ('TSRegexMultipleReplace.m', '    if (question && question())\n        return nil;\n    return [[TSRegexMultipleReplaceResult alloc]', '    return [[TSRegexMultipleReplaceResult alloc]'),
    'an edit is read back from the wrong place': ('TSRegexReplaceAllResult.m', '    splice.location = reader->previousEnd + TSReadNumber(bytes, &reader->byte);', '    splice.location = TSReadNumber(bytes, &reader->byte);'),
    'scope offsets are dropped': ('TSRegexReplaceAllResult.m', '        before += inside;\n', ''),
    'rules see the original text': ('TSRegexMultipleReplace.m', '        text = (NSString *)edited;\n', '        (void)edited;\n'),
    'disabled rules run': ('TSRegexMultipleReplace.m', 'TSRegexSearch *search = rule.enabled ? [self searchOfRule:rule inString:text', 'TSRegexSearch *search = YES ? [self searchOfRule:rule inString:text'),
    'anchoring bounds are used': ('TSRegexFindPattern.m', 'NSMatchingOptions matching = NSMatchingWithTransparentBounds | NSMatchingWithoutAnchoringBounds;', 'NSMatchingOptions matching = NSMatchingWithoutAnchoringBounds;'),
    'ICU surrogates are single units': ('TSRegexReplacementTemplate.m', '            NSUInteger size = MIN((NSUInteger)2, length - i);\n', '            NSUInteger size = 1;\n'),
    'ICU escapes take a whole character': ('TSRegexReplacementTemplate.m', '            block(TSRegexReplacementPieceEscape, NSMakeRange(i, 2), [s substringWithRange:NSMakeRange(i + 1, 1)], 0);\n            i += 2;\n',
        '            NSRange whole = [s rangeOfComposedCharacterSequenceAtIndex:i + 1];\n            block(TSRegexReplacementPieceEscape, NSMakeRange(i, NSMaxRange(whole) - i), [s substringWithRange:whole], 0);\n            i = NSMaxRange(whole);\n'),
    'unescaping drops line feeds': ('TSRegexReplacementTemplate.m', "            case 'n': resolved = '\\n'; break;\n", ''),
    'unescaping keeps \\0': ('TSRegexReplacementTemplate.m', "            case '0': resolved = 0; break;", "            case '0': resolved = '0'; break;"),
    'unescaping halves backslashes': ('TSRegexReplacementTemplate.m', "                put('\\\\', index, 1);\n                put('\\\\', index + 1, 1);\n", "                put('\\\\', index, 2);\n"),
    'unescaping is always on': ('TSRegexReplacementTemplate.m', '(options & TSRegexFindUnescapesReplacement) != 0', 'YES'),
    'whole words need a boundary before a non-word edge': ('TSRegexFindPattern.m', 'if (firstIsWord && !TSIsWordBoundaryNextTo(string, start, first.location))', 'if (!TSIsWordBoundaryNextTo(string, start, first.location))'),
    'whole words need a boundary after a non-word edge': ('TSRegexFindPattern.m', 'if (lastIsWord && !TSIsWordBoundaryNextTo(string, end, NSMaxRange(last) - 1))', 'if (!TSIsWordBoundaryNextTo(string, end, NSMaxRange(last) - 1))'),
    'ASCII around a word end reads the other way': ('TSRegexFindPattern.m', '            return outsideClass == TSWordClassOther;', '            return outsideClass == TSWordClassWord;'),
    'the low line is no word character': ('TSRegexFindPattern.m', " || (unit >= '0' && unit <= '9') || unit == '_';", " || (unit >= '0' && unit <= '9');"),
    'a character beyond ASCII next to an ASCII word end is decided without ICU': ('TSRegexFindPattern.m', '        if (outsideClass != TSWordClassUnknown)\n            return', '        if (YES)\n            return'),
    'a mark at the edge of the text is decided without ICU': ('TSRegexFindPattern.m', '    if (TSClassOfUnit([string characterAtIndex:inside]) == TSWordClassWord) {', '    if (YES) {'),
    'the edge of the text is no boundary': ('TSRegexFindPattern.m', "        if (outsideIsBefore ? index == 0 : index == string.length)\n            return YES;\n", ''),
    'a match of one code point reads its end again wrongly': ('TSRegexFindPattern.m', 'NSEqualRanges(first, last) ? firstIsWord :', 'NSEqualRanges(first, last) ? NO :'),
    'replacements keep their line endings': ('TSRegexSearch.m', 'return self.lineEnding ? TSRegexStringWithLineEnding(text, (NSString *)self.lineEnding) : text;', 'return text;'),
    'rule find strings keep their line endings': ('TSRegexMultipleReplace.m', '    if (lineEnding)\n        findString = TSRegexStringWithLineEnding(findString, (NSString *)lineEnding);\n', ''),
    'the set\'s syntax is ignored': ('TSRegexMultipleReplace.m', 'syntax:self.replacementSyntax]', 'syntax:TSRegexReplacementSyntaxICU]'),
    'a rule\'s case option is ignored': ('TSRegexMultipleReplace.m', 'return rule.ignoresCase ? options | TSRegexFindIgnoreCase : options;', 'return options;'),
    'rules take the other kind of options': ('TSRegexMultipleReplace.m', 'rule.usesRegularExpression ? self.regularExpressionOptions | TSRegexFindRegularExpression : self.textualOptions', 'rule.usesRegularExpression ? self.textualOptions | TSRegexFindRegularExpression : self.regularExpressionOptions'),
    'a missing unescape value reads as on': ('TSRegexMultipleReplace.m', 'if (unescapes.boolValue) regularExpressionOptions', 'if (!unescapes || unescapes.boolValue) regularExpressionOptions'),
    'booleans are written as numbers': ('TSRegexMultipleReplace.m', 'TSSettingsWholeWordKey: (textual & TSRegexFindWholeWord) ? @YES : @NO,', 'TSSettingsWholeWordKey: @((textual & TSRegexFindWholeWord) != 0),'),
    'numbers are read as booleans': ('TSRegexReplacementRule.m', 'if (CFGetTypeID((__bridge CFTypeRef)entryValue) != CFBooleanGetTypeID())\n        return NO;\n    *value = CFBooleanGetValue((__bridge CFBooleanRef)entryValue);', 'if (![entryValue isKindOfClass:[NSNumber class]])\n        return NO;\n    *value = [entryValue boolValue];'),
    'tab-separated lines without a tab are read': ('TSRegexMultipleReplace.m', '        if (firstTab.location == NSNotFound || firstTab.location == 0)\n            continue; // no replacement column, or nothing to find\n', '        if (firstTab.location == NSNotFound)\n            firstTab = NSMakeRange(line.length, 0);\n        if (firstTab.location == 0)\n            continue;\n'),
    'literal patterns are regular expressions': ('TSRegexFindPattern.m', '    if (options & TSRegexFindIgnoreMetacharacters) result |= NSRegularExpressionIgnoreMetacharacters;\n', ''),
    'Unix line separators are ignored': ('TSRegexFindPattern.m', '    if (options & TSRegexFindUseUnixLineSeparators) result |= NSRegularExpressionUseUnixLineSeparators;\n', ''),
    'literal patterns list group names': ('TSRegexPatternLexer.m', '        if (!(options & TSRegexFindIgnoreMetacharacters))\n            [self scan];', '        [self scan];'),
    'a file\'s literal option is dropped': ('TSRegexMultipleReplace.m', '    if (regexOptions & NSRegularExpressionIgnoreMetacharacters) regularExpressionOptions |= TSRegexFindIgnoreMetacharacters;\n', ''),
    'a file\'s Unix option is not written': ('TSRegexMultipleReplace.m', '    if (regex & TSRegexFindUseUnixLineSeparators) regexOptions |= NSRegularExpressionUseUnixLineSeparators;\n', ''),
    'the upper limit is not checked': ('TSRegexMultipleReplace.m', 'd >= 0 && d < 0x1p64 && d == floor(d)', 'd >= 0 && d == floor(d)'),
    'fractions are accepted': ('TSRegexMultipleReplace.m', ' && d == floor(d)))', '))'),
    'negative numbers are accepted': ('TSRegexMultipleReplace.m', 'if (!(d >= 0 && ', 'if (!(d > -2 && '),
    'large numbers are read as doubles': ('TSRegexMultipleReplace.m', 'if (d < 0x1p53) {', 'if (d < 0x1p64) {'),
    'large digits are not limited to 64 bits': ('TSRegexMultipleReplace.m', ' || negative || mantissa > UINT64_MAX)', ' || negative)'),
    'large fractions are rounded': ('TSRegexMultipleReplace.m', '        value /= 10;\n', '        value = (value + 5) / 10;\n'),
    'trailing zeros are kept': ('TSRegexMultipleReplace.m', 'while (m % 10 == 0) {', 'while (NO && m % 10 == 0) {'),
    'digits beyond 128 bits are refused': ('TSRegexMultipleReplace.m', '                tooBig = YES;\n                continue;\n', '                return NO;\n'),
    'the last of duplicate keys is used': ('TSRegexMultipleReplace.m', '        if (!members[key])\n', '        if (YES)\n'),
    'escaped keys are not decoded': ('TSRegexMultipleReplace.m', '[keyText rangeOfString:@"\\\\"].location == NSNotFound\n', 'YES\n'),
    'numbers are read from NSJSONSerialization': ('TSRegexMultipleReplace.m', 'return TSUnsignedValueOfNumberText(numberText, result);', 'return TSUnsignedValueOfNumberText([value stringValue], result);'),
    'other encodings are read as UTF-8': ('TSRegexMultipleReplace.m', 'initWithData:data encoding:TSJSONEncodingOfData(data).encoding];', 'initWithData:data encoding:NSUTF8StringEncoding];'),
    'numbers reach NSJSONSerialization as they are': ('TSRegexMultipleReplace.m', 'JSONObjectWithData:TSJSONDataWithPlainNumbers(data) options:0', 'JSONObjectWithData:data options:0'),
    'numbers in strings are replaced': ('TSRegexMultipleReplace.m', '        } else if (c == \'"\') {\n            inString = YES;\n', '        } else if (NO) {\n'),
    'escaped quotes end strings': ('TSRegexMultipleReplace.m', "            if (c == '\\\\')\n                i++;\n            else if", "            if"),
    'only the first character of a number is replaced': ('TSRegexMultipleReplace.m', '            while (i + 1 < count && TSIsJSONNumberCharacter', '            while (NO && TSIsJSONNumberCharacter'),
    'plus signs end a number': ('TSRegexMultipleReplace.m', "c == '.' || c == '+' || c == '-'", "c == '.' || c == '-'"),
    'numbers are replaced byte by byte': ('TSRegexMultipleReplace.m', '    TSJSONEncoding encoding = TSJSONEncodingOfData(data);\n    NSMutableData *plain', '    TSJSONEncoding encoding = {NSUTF8StringEncoding, 1, NO};\n    NSMutableData *plain'),
    'big-endian units are read little-endian': ('TSRegexMultipleReplace.m', 'unit[encoding.bigEndian ? i : encoding.width - 1 - i]', 'unit[NO ? i : encoding.width - 1 - i]'),
    'big-endian units are written little-endian': ('TSRegexMultipleReplace.m', 'unit[encoding.bigEndian ? encoding.width - 1 : 0] = character;', 'unit[0] = character;'),
    'leading zeros are accepted': ('TSRegexMultipleReplace.m', "    if (*digits == '0' && digits[1] && ", "    if (NO && "),
    'a minus sign needs no digit': ('TSRegexMultipleReplace.m', "    if (!(*digits >= '0' && *digits <= '9'))\n        return NO;\n", ""),
    'an exponent may follow a point': ('TSRegexMultipleReplace.m', "    if (e && !(e[-1] >= '0' && e[-1] <= '9'))", "    if (NO)"),
    'a number may end in a non-digit': ('TSRegexMultipleReplace.m', "    return last >= '0' && last <= '9';", "    return last || YES;"),
    'the double need not read all of the text': ('TSRegexMultipleReplace.m', '    if (!*end) {', '    if (YES) {'),
    'the Decimal need not read all of the text': ('TSRegexMultipleReplace.m', '    if (*s)\n        return NO;\n    if (m != 0) {', '    if (m != 0) {'),
    'replace all does not end with 1': ('TSRegexSearch.m', '    tell(searchedLength, found);\n', ''),
    'replace all reports every match': ('TSRegexSearch.m', 'if (found % 256 == 0)', 'if (found % 1 == 0)'),
    'replace all counts the scope range only': ('TSRegexSearch.m', '        searchedBefore += searchRange.length;\n', '        searchedBefore += searchRange.length;\n        found = 0;\n'),
    'replace all measures the scope range only': ('TSRegexSearch.m', 'tell(searchedBefore + (NSMaxRange(match) - searchRange.location), found);', 'tell(NSMaxRange(match) - searchRange.location, found);'),
    'the end of a scope range is not reported': ('TSRegexSearch.m', '        if (index + 1 < rangeCount)\n            tell(searchedBefore, found);\n', ''),
    'a cancelled scope range is reported': ('TSRegexSearch.m', '        if (question && question())\n            return NO;\n        if (stopped)\n            break;\n        if (rangeDone)\n            rangeDone(index, searchRange);\n', '        if (rangeDone)\n            rangeDone(index, searchRange);\n        if (question && question())\n            return NO;\n        if (stopped)\n            break;\n'),
    'a disabled rule is not reported': ('TSRegexMultipleReplace.m', '            if (progress)\n                progress(ruleIndex, ruleCount, 1.0);\n', '            if (progress && error)\n                progress(ruleIndex, ruleCount, 1.0);\n'),
    'an unusable rule is not reported': ('TSRegexMultipleReplace.m', '            if (progress)\n                progress(ruleIndex, ruleCount, 1.0);\n', '            if (progress && !error)\n                progress(ruleIndex, ruleCount, 1.0);\n'),
    'a rule reports the next index': ('TSRegexMultipleReplace.m', 'progress(ruleIndex, ruleCount, fraction); }', 'progress(ruleIndex + 1, ruleCount, fraction); }'),
    'line feeds are kept for any line ending': ('TSRegexSearch.m', '(singleEnding != 0 && unit == singleEnding)', "(unit == '\\n' || (singleEnding != 0 && unit == singleEnding))"),
    'line separators are kept': ('TSRegexSearch.m', ' case 0x2028:', ''),
    'look-alikes in the text are ignored': ('TSRegexFindPattern.m', 'if (!((word->_others || word->_astralOthers || word->_hasDigit) && ', 'if (!(NO && '),
    'look-alikes outside the BMP are ignored': ('TSRegexFindPattern.m', 'quick->_astralOthers = astral.count ? astral : nil;', 'quick->_astralOthers = nil;'),
    'literal matches are not checked': ('TSRegexFindPattern.m', 'NSRange found = [string rangeOfString:word options:NSAnchoredSearch range:NSMakeRange(at, limit - at)];', 'NSRange found = NSMakeRange(at, quick->_length);'),
    'quick words may hold any character': ('TSRegexFindPattern.m', '        if (!TSIsQuickCharacter(u[i]))\n            return nil;\n', ''),
    'decomposable words are quick': ('TSRegexFindPattern.m', "    if (length == 0 || [word rangeOfCharacterFromSet:NSCharacterSet.nonBaseCharacterSet].location != NSNotFound\n        || [word.decomposedStringWithCanonicalMapping compare:word options:NSLiteralSearch] != NSOrderedSame)", "    if (length == 0 || [word rangeOfCharacterFromSet:NSCharacterSet.nonBaseCharacterSet].location != NSNotFound)"),
    'the skip goes one too far': ('TSRegexFindPattern.m', 'quick->_skip[u[i] & 0xFF] = (uint32_t)(length - 1 - i);', 'quick->_skip[u[i] & 0xFF] = (uint32_t)(length - i);'),
    'the character before a match is not checked': ('TSRegexFindPattern.m', 'if (at > 0 && !TSIsQuickCharacter(', 'if (NO && !TSIsQuickCharacter('),
    'soft hyphens are quick': ('TSRegexFindPattern.m', ' && c != 0xAD)', ')'),
    'controls are quick': ('TSRegexFindPattern.m', "return (c == '\\t' || c == '\\n' || (c >= 0x20 && c < 0x7F) || (c >= 0xA0 && c < 0x0300 && c != 0xAD)", "return ((c < 0x0300 && c != '\\r')"),
    'short search ranges are not asked about': ('TSRegexSearch.m', '        if (question && question())\n            return NO;\n        if (stopped)', '        if (cancelled)\n            return NO;\n        if (stopped)'),
    'find all forgets a cancellation': ('TSRegexSearch.m', '[self.pattern enumerateMatchesInString:self.string range:searchRange cancellation:question', '[self.pattern enumerateMatchesInString:self.string range:searchRange cancellation:isCancelled'),
    'rules are not asked about': ('TSRegexMultipleReplace.m', '        if (question && question())\n            return nil;\n        TSRegexReplacementRule *rule = self.rules[ruleIndex];\n', '        TSRegexReplacementRule *rule = self.rules[ruleIndex];\n'),
    'highlight rules are not asked about': ('TSRegexMultipleReplace.m', '        // Asked for every rule, also one that is off or cannot be used.\n        if (question && question())\n            return nil;\n', ''),
    'other numbers beside digits are ignored': ('TSRegexFindPattern.m', "    quick->_hasDigit = [own intersectsIndexesInRange:NSMakeRange('0', 10)];", "    quick->_hasDigit = NO;"),
    'numbers outside the BMP are ignored': ('TSRegexFindPattern.m', '[astralNumbers containsObject:scalar]', 'NO'),
    'other numbers are quick': ('TSRegexFindPattern.m', '        && ![TSNumbersButASCIIDigits() characterIsMember:c];', ';'),
    'equal lengths are taken as no change': ('TSRegexReplaceAllResult.m', '    if (delta != 0)\n        return TSRegexRangeChanged;\n', '    return delta != 0 ? TSRegexRangeChanged : TSRegexRangeKept;\n'),
    'a caret ignores shorter matches': ('TSRegexReplaceAllResult.m', '        total += changes[i].delta;\n', '        total += 0;\n'),
    'a caret on the start of a match goes to its end': ('TSRegexReplaceAllResult.m', '        if (location == change.location)\n', '        if (NO)\n'),
    'the progress of a stretch without matches is asked about every time': ('TSRegexFindPattern.m', ': ++reportsUnasked == 256;', ': YES;'),
    'a regex match past the range is kept': ('TSRegexFindPattern.m', '        if (match.location < range.location || NSMaxRange(match) > NSMaxRange(range)) {\n            *stop = YES;\n            return;\n        }\n', ''),
    'empty selected ranges are searched': ('TSRegexSearch.m', '        if (value.rangeValue.length > 0)\n            [parts addObject:value];\n', '        [parts addObject:value];\n'),
    'a typed search going backwards keeps the selection': ('TSRegexSearch.m', '        return NSMaxRange(match) <= limit && !NSEqualRanges(match, selection);', '        return NSMaxRange(match) <= limit;'),
    'a selection search goes round from the selection': ('TSRegexSearch.m', '    if (self.inSelection)\n        return matches.count', '    if (NO)\n        return matches.count'),
    'Replace takes a match outside the selection': ('TSRegexSearch.m', '[self.pattern enumerateMatchesInString:self.string range:selection cancellation:nil', '[self.pattern enumerateMatchesInString:self.string range:NSMakeRange(0, self.string.length) cancellation:nil'),
    'tab-separated lines split at line feeds only': ('TSRegexMultipleReplace.m', '[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]', '[text componentsSeparatedByString:@"\\n"]'),
    'a disabled rule is written as enabled': ('TSRegexReplacementRule.m', '    if (!self.enabled)\n        entry[TSEntryEnabledKey] = @NO;\n', ''),
    'canonically equal rules are the same': ('TSRegexReplacementRule.m', 'return [first compare:(NSString *)second options:NSLiteralSearch] == NSOrderedSame;', 'return [first isEqual:second] || [first compare:(NSString *)second] == NSOrderedSame;'),
}


def run(sources: Path, tmp: Path, strict: bool = True) -> subprocess.CompletedProcess:
    """Runs the engine test, then compares the OgreKit syntax with OgreKit itself (Frameworks/OgreKit.framework)."""
    # A mutation may leave a variable unused, so only the real sources are compiled with -Werror.
    warnings = ['-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter'] if strict else ['-w']
    engine_sources = list(map(str, sorted(sources.glob('*.m'))))
    exe = tmp / 'regex-find-engine'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', *warnings, '-framework', 'Foundation', '-I', str(sources),
                    str(root / 'Tests/RegexFindEngine.m'), *engine_sources, '-o', str(exe)], check=True)
    first = subprocess.run([str(exe)], capture_output=True, text=True, timeout=120)
    if first.returncode:
        return first
    ogre = tmp / 'regex-find-ogrekit'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', *warnings, '-F', str(frameworks), '-framework', 'OgreKit', '-framework', 'Foundation',
                    '-I', str(sources), str(root / 'Tests/RegexFindOgreKitReplacement.m'), *engine_sources, '-o', str(ogre)], check=True)
    second = subprocess.run([str(ogre)], capture_output=True, text=True, timeout=300, env=dict(os.environ, DYLD_FRAMEWORK_PATH=str(frameworks)))
    return subprocess.CompletedProcess(second.args, second.returncode, first.stdout + second.stdout, second.stderr)


def check_message_tables():
    """Every message of the engine is in AdvancedFindEngine.strings of every language, and nothing else is."""
    import json, re
    keys = set()
    for path in find_dir.glob('*.m'):
        # As the compiler reads them: \\ is one backslash.
        keys |= {re.sub(r'\\(.)', r'\1', k) for k in re.findall(r'NSLocalizedStringFromTable\(@"((?:[^"\\]|\\.)*)", @"AdvancedFindEngine"', path.read_text(encoding='utf-8'))}
    problems = []
    for table in sorted((root / 'Resources/Interfaces').glob('*.lproj/AdvancedFindEngine.strings')):
        data = json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(table)], capture_output=True, check=True).stdout)
        if set(data) != keys:
            problems.append(f'{table.parent.name}: missing {sorted(keys - set(data))}, extra {sorted(set(data) - keys)}')
        if table.parent.name != 'en.lproj':
            problems += [f'{table.parent.name}: untranslated {k!r}' for k, v in data.items() if v == k]
    languages = {p.name for p in (root / 'Resources/Interfaces').glob('*.lproj')} - {'Base.lproj'}
    found = {p.parent.name for p in (root / 'Resources/Interfaces').glob('*.lproj/AdvancedFindEngine.strings')}
    problems += [f'{name}: no AdvancedFindEngine.strings' for name in sorted(languages - found)]
    if len(keys) < 5 or problems:
        sys.exit('FAIL message tables: ' + '; '.join(problems or ['messages not found in the sources']))
    print(f'PASS: the {len(keys)} messages of the engine are translated in {len(found)} languages')


parser = argparse.ArgumentParser()
parser.add_argument('--mutations', action='store_true')
args = parser.parse_args()
engine = ['TSRegexFindOptions', 'TSRegexFindPattern', 'TSRegexReplacementTemplate', 'TSRegexFindReplacement', 'TSRegexReplaceAllResult', 'TSRegexSearch', 'TSRegexReplacementRule', 'TSRegexMultipleReplace',
          'TSRegexPatternLexer', 'TSRegexOnigmoIncompatibility']
check_message_tables()
with tempfile.TemporaryDirectory(prefix='texshop-regex-find-') as tmp:
    tmp = Path(tmp)
    sources = tmp / 'src'
    sources.mkdir()
    for name in engine:
        for ext in ('.h', '.m'):
            shutil.copy(find_dir / (name + ext), sources)
    shutil.copy(root / 'Sources/Syntax/TSSyntaxRole.h', sources) # the roles of the pattern lexer's tokens (an enum only)
    result = run(sources, tmp)
    print(result.stdout, end='')
    if result.returncode:
        sys.exit(result.stderr or 'FAIL')
    if args.mutations:
        for label, (name, old, new) in MUTATIONS.items():
            original = (find_dir / name).read_text()
            assert original.count(old) == 1, (label, old)
            (sources / name).write_text(original.replace(old, new))
            mutated = run(sources, tmp, strict=False)
            (sources / name).write_text(original)
            if mutated.returncode == 0:
                sys.exit(f'MUTATION SURVIVED: {label}')
            print(f'PASS: mutation caught: {label}')
