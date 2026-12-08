#!/usr/bin/env python3
"""Character Info (Sources/Panels/TSGlyphPopoverController.m) in the twelve languages:
the name and table of one character from ICU, the code points of a character made of
several, the counts of several characters as the status bar counts them, their code points, readable colors in light and
dark appearance, whole text, and the size of the popover (Tests/GlyphPopover.m).
Nothing is shown on screen; it runs with a temporary HOME.

Block names in other languages are read from the Character Viewer of macOS (UnicodeBlocks_Title.loctable).
The names shown for every block of ICU, in every language, are checked against the table as this script reads
it, for the table of this Mac, for copies given with --tables, and for a missing, broken or incomplete table,
which give the English names.

  --images DIR      also write the popover of the English and Japanese cases, light and dark, as PNG files
  --tables FILE...  copies of UnicodeBlocks_Title.loctable of other versions of macOS to check as well
  --mutation NAME   check that the test fails with a known mistake in the product code"""
from pathlib import Path
import argparse
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
from source_tree import include_args, source_file
from mutation_outcome import broken, probe_check_failed, replace_counted

root = Path(__file__).resolve().parents[1]
interfaces = root / 'Resources/Interfaces'
controller = source_file(root, 'TSGlyphPopoverController.m')

# Mistakes the test must catch: name, (old, new) in the controller.
MUTATIONS = {
    # A character of several code points shows its text as a name again, without the gray label around it.
    'no-tag': ('[NSMutableArray arrayWithObject:described ? name : [self tagAround:name]]', '[NSMutableArray arrayWithObject:name]'),
    # The color the details had: a disabled control's text.
    'disabled-color': ('NSTextField *value = TSInfoLabel(@"", font, NSColor.labelColor, identifier);',
                       'NSTextField *value = TSInfoLabel(@"", font, NSColor.disabledControlTextColor, identifier);'),
    # Names, code points and values can no longer be selected and copied.
    # The surrogates of a code point in the list of several cannot be selected and copied, as the code point beside them can.
    'surrogates-not-copyable': ('[line addObject:TSInfoCopyable(TSInfoLabel(surrogates, TSInfoCodeFont(), NSColor.secondaryLabelColor, [prefix stringByAppendingString:@"surrogates"]))];',
                                '[line addObject:TSInfoLabel(surrogates, TSInfoCodeFont(), NSColor.secondaryLabelColor, [prefix stringByAppendingString:@"surrogates"])];'),
    'not-copyable': ('    field.selectable = YES;\n', '    field.selectable = NO;\n'),
    # The list of the code points of one character grows without end instead of scrolling.
    'list-unbounded': ('    self.codePointScrollHeight.constant = MIN(ceil(size.height), TSInfoCodePointRowsMaximumHeight);', '    self.codePointScrollHeight.constant = ceil(size.height);'),
    # The popover keeps a fixed width and cuts long names off.
    'no-wrap': ('    BOOL wraps = natural > width;', '    BOOL wraps = NO;'),
    # The surrogate pair is no longer shown beside the code point.
    'no-surrogates': ('    if (surrogates) codePoint = [NSString stringWithFormat:@"%@ %@", codePoint, surrogates];', ';'),
    # A variation sequence is taken for a character of several code points.
    'no-variant': ('NSString *modifier = (codePoints.count == 2) ? TSModifierDescription(codePoints[0].intValue, codePoints[1].intValue) : nil;', 'NSString *modifier = nil;'),
    # A skin tone is given to a letter, which takes none: "LATIN CAPITAL LETTER A (Fitzpatrick Type 4)".
    # A block name switched to the name of Unicode goes back to the translation when its code point is opened again.
    'forget-switched-block': ('            if (unicode) TSInfoSetText(value, englishBlock, valueWidth);\n', ''),
    # The tooltip keeps the name of Unicode after the block name has been switched to it.
    'tooltip-unchanged': ('    field.toolTip = names[unicode ? 0 : 1];\n', ''),
    'tone-after-anything': (' && u_hasBinaryProperty(base, UCHAR_EMOJI_MODIFIER_BASE)', ''),
    # The table leaves the leading edge of the name: the column centers what it holds.
    'table-centered': ('NSStackView *column = TSInfoStack(NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeLeading, TSInfoPartGap, parts);',
                       'NSStackView *column = TSInfoStack(NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeCenterX, TSInfoPartGap, parts);'),
    # The code points of several characters break into lines inside a surrogate pair.
    'break-anywhere': ('    return [self.codePointStarts containsIndex:charIndex];', '    return YES;'),
    # Closing one code point closes them all.
    'close-all': ('        [self.openCodePoints removeIndex:index];', '        [self.openCodePoints removeAllIndexes];'),
    # The words counted by the spelling checker again, which finds none in "ううう".
    'spell-words': ('    TSStatusBarCountSelection(text, selected, &counts);\n',
                    '    TSStatusBarCountSelection(text, selected, &counts);\n'
                    '    counts.selectedWords = (NSUInteger)MAX(0, [NSSpellChecker.sharedSpellChecker countWordsInString:[text substringWithRange:selected.firstObject.rangeValue] language:nil]);\n'),
    # Lines counted by line feeds in the selection, as before.
    'newline-lines': ('    TSStatusBarCountSelection(text, selected, &counts);\n',
                      '    TSStatusBarCountSelection(text, selected, &counts);\n'
                      '    counts.selectedLines = [[text substringWithRange:selected.firstObject.rangeValue] componentsSeparatedByString:@"\\n"].count;\n'),
    # Every code point of a long selection is listed again.
    'list-everything': ('TSFirstCodePoints(self.text, self.ranges, TSInfoCodePointsShown, &more)', 'TSFirstCodePoints(self.text, self.ranges, NSUIntegerMax, &more)'),
    # The lines of the selection alone forget a CR LF that ends just at a range: they differ from the status bar's.
    'nearby-crlf': ('TSStatusBarCounting.m', "    NSUInteger ends = (previous == '\\r' && CFStringGetCharacterFromInlineBuffer(buffer, (CFIndex)from) == '\\n') ? 1 : 0;\n",
                    '    NSUInteger ends = 0;\n'),
    # Only the first of several selected ranges is counted and shown.
    'first-range-only': ('    for (NSValue *value in ranges) {\n        NSRange range = value.rangeValue;\n        if (range.location >= text.length',
                         '    for (NSValue *value in [ranges subarrayWithRange:NSMakeRange(0, MIN(1u, ranges.count))]) {\n        NSRange range = value.rangeValue;\n        if (range.location >= text.length'),
    # The abbreviations of the Character Viewer's table are not spelled out: CJK Unified Ideographs Ext. B stays in English.
    'no-abbreviations': ('TSUnicodeBlockNames.m', '@[@"\\\\bext\\\\.", @"extension"], ', ''),
    # Portuguese of Portugal takes the Brazilian names.
    'portugal-as-brazil': ('TSUnicodeBlockNames.m', '@"pt-PT": @"pt_PT", ', '@"pt-PT": @"pt_BR", '),
    # The table is read again for every name.
    'read-every-time': ('TSUnicodeBlockNames.m', '    if (!CachedTranslations)\n', ''),
    # A click on a disclosure triangle does not open the code point.
    'no-open': ('        [self.openCodePoints addIndex:index];', '        ;'),
    # Control characters lose their names: TAB is "Unknown".
    'no-control-names': ('    if ([pictureName hasPrefix:@"SYMBOL FOR "]) return [pictureName substringFromIndex:@"SYMBOL FOR ".length];\n', ''),
    # The misspelled original name of U+FE18 ("BRAKCET") instead of its correction.
    'no-correction': ('TSICUName(c, U_CHAR_NAME_ALIAS) ?: TSICUName(c, U_UNICODE_CHAR_NAME)', 'TSICUName(c, U_UNICODE_CHAR_NAME)'),
    # The box of a glyph follows the line height only: stacked marks are cut off.
    'ink-ignored': ('    return hasInk ? CGRectUnion(typographic, ink) : typographic;', '    return typographic;'),
    # The box takes a size rounded up as it is, a point larger than the largest box at times.
    'box-unbounded': ('    _boxSize = NSMakeSize(MIN(maximum, MAX(minimum, ceil(CGRectGetWidth(covered)) + 2 * TSInfoGlyphPadding)),\n                          MIN(maximum, MAX(minimum, ceil(CGRectGetHeight(covered)) + 2 * TSInfoGlyphPadding)));',
                      '    _boxSize = NSMakeSize(MAX(minimum, ceil(CGRectGetWidth(covered)) + 2 * TSInfoGlyphPadding),\n                          MAX(minimum, ceil(CGRectGetHeight(covered)) + 2 * TSInfoGlyphPadding));'),
    # A long sequence is drawn whole, cut off by its box, instead of how it begins.
    'no-beginning': ('    for (NSString *beginning in TSBeginningTexts(character)) {', '    for (NSString *beginning in @[]) {'),
    # Only what comes before the first joiner is tried: a thumb with 800 skin tones is drawn with all of them, cut off.
    'longest-beginning-only': ('    for (int i = 0; i < 4; i++) {\n        if (ends[i] == 0', '    for (int i = 0; i < 1; i++) {\n        if (ends[i] == 0'),
    # A beginning is made smaller than the readable size: a thumb with 800 skin tones at a fraction of a point.
    'tiny-beginning': ('room, MIN(TSInfoGlyphReadableSize, pointSize), &covered, &fits);\n            if (fits) break;', 'room, 1, &covered, &fits);\n            if (fits) break;'),
    # A glyph too large for its box draws beyond it.
    'no-clip': ('    CGContextClipToRect(context, bounds);\n', ''),
    # The first joiner is searched for by characters, which finds none after an emoji with a skin tone: "👩…".
    # The last row of a long character says only "…", not how many code points are not listed.
    'more-uncounted': ('TSInfoLabel(MoreCodePointsText(total - TSInfoCodePointsShown),', 'TSInfoLabel(@"\\u2026",'),
    # The beginnings are cut from what is drawn, after the dotted circle before a mark: 40 vowel signs become "◌…".
    'beginning-of-drawn': ('in TSBeginningTexts(character)) {', 'in TSBeginningTexts(glyph.string)) {'),
    # A first code point is cut from what says how it is drawn: a keycap becomes "1…", a heart with emoji style "❤…".
    'unstyled-beginning': ('text.length ? NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:0]) : 0, styled, firstCodePoint};', 'text.length ? NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:0]) : 0, 0, firstCodePoint};'),
    # A beginning with no ink of its own is not drawn as a dotted square: a joiner before vowel signs shows "…" alone.
    'beginning-not-squared': ('    if (!text.length || TSDrawsNothing(TSGlyphString(text, pointSize, color))) {',
                              '    if (!beginning && (!text.length || TSDrawsNothing(TSGlyphString(text, pointSize, color)))) {'),
    # A beginning is drawn in the color of text whatever it is: the symbol for SPACE as dark as a glyph.
    'beginning-one-color': ('    NSColor *color = pictured ? NSColor.secondaryLabelColor : NSColor.labelColor;\n    if (!text.length',
                            '    NSColor *color = (pictured && !beginning) ? NSColor.secondaryLabelColor : NSColor.labelColor;\n    if (!text.length'),
    'joiner-by-characters': ('[text rangeOfString:@"\\u200D" options:NSLiteralSearch]', '[text rangeOfString:@"\\u200D"]'),
    # Whether a sequence is shortened is told by the estimate on the way down, before the readable size itself is
    # measured: copyright and 11 hearts, which fit at 9 points, become "©…".
    'estimate-only': ('        pointSize = MAX(smallest, pointSize * room / largest * (round ? 0.95 : 1));',
                      '        if (pointSize * room / largest * (round ? 0.95 : 1) < smallest) break;\n        pointSize = pointSize * room / largest * (round ? 0.95 : 1);'),
    # The glyph is not drawn at all.
    'no-draw': ('    CTLineDraw(line, context);\n', ''),
    # A character without ink of its own (a joiner, EM SPACE) leaves its box empty.
    'empty-box': ('    if (!text.length || TSDrawsNothing(TSGlyphString(text, pointSize, color))) {', '    if (!text.length) {'),
}

parser = argparse.ArgumentParser()
parser.add_argument('--images')
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--tables', nargs='*', default=[])
args = parser.parse_args()

languages = [p.stem for p in sorted(interfaces.glob('*.lproj')) if (p / 'Localizable.strings').exists()]
assert len(languages) == 12, languages
SYSTEM_TABLE = Path('/System/Library/Input Methods/CharacterPalette.app/Contents/Resources/UnicodeBlocks_Title.loctable')
# The language of the table for each folder of TeXShop: pt is Brazilian Portuguese.
TABLE_LANGUAGE = {'en': 'en', 'pt': 'pt_BR', 'pt-PT': 'pt_PT'}


def key(name):
    """The table's names abbreviate a few words ("CJK Unified Ideographs Ext. J", "Arabic Math Alphabetic Symbols")."""
    name = name.lower()
    for short, full in ((r'\bext\.', 'extension'), (r'\bsupp\.', 'supplement'), (r'\bdesc\.', 'description'), (r'\bmath\b', 'mathematical')):
        name = re.sub(short, full, name)
    return re.sub(r'[^a-z0-9]', '', name)


def in_table(table, language, name):
    try:
        names = plistlib.loads(Path(table).read_bytes()).get(TABLE_LANGUAGE.get(language, language), {})
    except Exception:
        return False
    return key(name) in {key(k) for k in names}


def expected_names(table, language, english):
    """What Character Info should show for the English block names, read from a table of the Character Viewer."""
    try:
        data = plistlib.loads(Path(table).read_bytes())
    except Exception:
        data = None
    names = data.get(TABLE_LANGUAGE.get(language, language)) if isinstance(data, dict) else None
    names = {key(k): v for k, v in names.items() if isinstance(k, str) and isinstance(v, str) and v} if isinstance(names, dict) else {}
    return {name: names.get(key(name), name) for name in english}

with tempfile.TemporaryDirectory(prefix='texshop-glyph-popover-') as tmp:
    tmp = Path(tmp)
    sources = {'TSGlyphPopoverController.m': controller.read_text(), 'TSUnicodeBlockNames.m': source_file(root, 'TSUnicodeBlockNames.m').read_text(),
               'TSStatusBarCounting.m': source_file(root, 'TSStatusBarCounting.m').read_text()}
    if args.mutation:
        mutation = MUTATIONS[args.mutation]
        name, old, new = mutation if len(mutation) == 3 else ('TSGlyphPopoverController.m', *mutation)
        sources[name] = replace_counted(sources[name], old, new, args.mutation)
    for name, source in sources.items():
        (tmp / name).write_text(source)
    binary = tmp / 'GlyphPopover'
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-licucore',
                            '-I', str(root / 'Tests'), *include_args(root), str(root / 'Tests/GlyphPopover.m'), str(tmp / 'TSGlyphPopoverController.m'),
                            str(tmp / 'TSUnicodeBlockNames.m'), str(tmp / 'TSStatusBarCounting.m'), str(source_file(root, 'NSString-Extras.m')), '-o', str(binary)],
                           capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = tmp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    env = {**os.environ, 'HOME': str(home), 'CFFIXED_USER_HOME': str(home)}

    # The block names, for every block of ICU, every language and every table.
    damaged = tmp / 'broken'
    damaged.mkdir()
    (damaged / 'garbage.loctable').write_bytes(b'\x00\x01 not a property list')
    (damaged / 'array.loctable').write_bytes(plistlib.dumps(['en', 'ja'], fmt=plistlib.FMT_BINARY))
    (damaged / 'values.loctable').write_bytes(plistlib.dumps({'ja': {'Basic Latin': 3, 'Hiragana': ''}, 'de': ['Basic Latin'], 'en': 'x'}, fmt=plistlib.FMT_BINARY))
    tables = ([SYSTEM_TABLE] if SYSTEM_TABLE.exists() else []) + [Path(p) for p in args.tables]
    others = [damaged / 'garbage.loctable', damaged / 'array.loctable', damaged / 'values.loctable', tmp / 'missing.loctable']
    block_failures = 0
    # The FAIL lines of the checks made here, in Python.
    fail_lines = []

    def fail(line):
        print(line)
        fail_lines.append(line)

    def stopped(what, out):
        """Stops the test as broken when a run of the probe ended without a failed check (a signal, or a
        status without a FAIL line); an exception raised by the code under test is a FAIL line."""
        if out.returncode and not probe_check_failed(out):
            broken(f'{what} ended with status {out.returncode} without a failed check: {(out.stdout + out.stderr)[-500:]}')

    def dump(table, language):
        out = subprocess.run([str(binary), '--dump-blocks', str(table), language], capture_output=True, text=True, timeout=120, env=env)
        stopped(f'the probe (--dump-blocks {table.name} {language})', out)
        if out.returncode:
            print(out.stdout[-500:], end='')
            return None
        return json.loads(out.stdout)

    english = dump(tmp / 'missing.loctable', 'en') or {}
    if len(english) < 300 or any(k != v for k, v in english.items()):
        fail(f'FAIL: without a table every block is shown by its English name ({len(english)} blocks)')
        block_failures += 1
    for table in tables + others:
        for language in languages:
            shown = dump(table, language)
            want = expected_names(table, language, english)
            if shown != want:
                bad = [n for n in want if (shown or {}).get(n) != want[n]]
                fail(f'FAIL: {table.name} {language}: {len(bad)} block names differ, such as {bad[:3]}' if shown is not None else f'FAIL: {table.name} {language}: an exception was raised')
                block_failures += 1
        if table in tables:
            for language in ('ja', 'de', 'pt', 'pt-PT', 'ro', 'zh_CN'):
                want = expected_names(table, language, english)
                print(f'blocks: {table} {language}: {sum(want[n] != n for n in want)} of {len(want)} blocks named otherwise than in English, '
                      f'{sum(in_table(table, language, n) for n in want)} found in the table')
    # The table is read once: names are still found after the file is gone.
    if SYSTEM_TABLE.exists():
        copy = tmp / 'once.loctable'
        copy.write_bytes(SYSTEM_TABLE.read_bytes())
        out = subprocess.run([str(binary), '--read-once', str(copy)], capture_output=True, text=True, timeout=120, env=env)
        stopped('the probe (--read-once)', out)
        if out.returncode or out.stdout.strip() != 'read once':
            fail(f'FAIL: the table is read once: {out.stdout.strip()} {out.stderr[-300:]}')
            block_failures += 1
    # The check after an update of macOS (Scripts/check-unicode-block-titles.py): 0 for a good table, 1 for a table
    # that is missing, broken, without a language of TeXShop, or with names of another kind or none in a language.
    if SYSTEM_TABLE.exists():
        good = plistlib.loads(SYSTEM_TABLE.read_bytes())
        def variant(name, change):
            table = json.loads(json.dumps(good))
            change(table)
            (damaged / name).write_bytes(plistlib.dumps(table, fmt=plistlib.FMT_BINARY))
            return damaged / name
        checker_cases = [(SYSTEM_TABLE, 0), (tmp / 'missing.loctable', 1), (damaged / 'garbage.loctable', 1), (damaged / 'array.loctable', 1),
                         (damaged / 'values.loctable', 1),
                         (variant('bad-value.loctable', lambda t: t.update(ja={k: {'new_format': v} for k, v in t['ja'].items()})), 1),
                         (variant('empty-japanese.loctable', lambda t: t.update(ja={})), 1),
                         (variant('no-romanian.loctable', lambda t: t.pop('ro')), 1),
                         (variant('one-empty-name.loctable', lambda t: t['de'].update({'Basic Latin': ' '})), 1),
                         (variant('unknown-name.loctable', lambda t: t['ja'].update({'Klingon Ext. Z': 'クリンゴン'})), 1),
                         (variant('no-japanese-hiragana.loctable', lambda t: t['ja'].pop('Hiragana')), 1)]
        for table, status in checker_cases:
            out = subprocess.run([sys.executable, str(root / 'Scripts/check-unicode-block-titles.py'), str(table)], capture_output=True, text=True, timeout=300)
            # A traceback ends the script with 1 too, without checking the table.
            if out.returncode < 0 or 'Traceback' in out.stderr:
                broken(f'check-unicode-block-titles.py {table.name} stopped with an error: {out.stderr[-500:]}')
            if out.returncode != status:
                fail(f'FAIL: check-unicode-block-titles.py {table.name} ends with {out.returncode}, not {status}: {out.stdout[-400:]}')
                block_failures += 1
    if block_failures:
        fail(f'FAIL: {block_failures} block name checks')

    # The popover in each language, with the names this Mac's table gives.
    entries = []
    for language in languages:
        names = tmp / f'blocks-{language}.json'
        names.write_text(json.dumps(expected_names(SYSTEM_TABLE, language, english), ensure_ascii=False))
        entries.append(f'{language}|{interfaces / (language + ".lproj") / "Localizable.strings"}|{names}')
    extra = []
    if args.images:
        Path(args.images).mkdir(parents=True, exist_ok=True)
        extra = ['--images', str(Path(args.images).resolve())]
    result = subprocess.run([str(binary), *extra, *entries], capture_output=True, text=True, timeout=900, env=env)
    print(result.stdout[-20000:], end='')
    if result.returncode and not result.stdout.strip():
        print(result.stderr[-3000:], file=sys.stderr)
    stopped('the probe', result)
    fail_lines += [line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL')]
    failed = bool(block_failures or result.returncode)
    if args.mutation:
        if not failed:
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        print(f'PASS: detected mutation {args.mutation}: {fail_lines[0]}')
        sys.exit(0)
    sys.exit(1 if failed else 0)
