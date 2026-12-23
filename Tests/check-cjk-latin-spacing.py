#!/usr/bin/env python3
"""Japanese and Chinese interface text has no space between CJK and Latin letters or digits.

macOS writes these languages without such a space and adds the visual gap when it draws
the text. Korean separates words with spaces, so it is not checked. The help pages are
not interface text.

Code quoted in the text keeps its spaces, so that it can be read: a backslash escape such
as \\h or \\section in the regular expression cheat sheet may be followed by a space.

macOS adds no gap before a backslash, so in Japanese a TeX command such as \\UTF right after
kana or kanji is preceded by a thin space (U+2009, written \\U2009 in .strings), which is as
wide as the gap macOS draws between kana and a Latin letter.
"""
from pathlib import Path
import re, sys

root = Path(__file__).resolve().parents[1]
CJK = '[　-〿぀-ヿ㐀-鿿！-｠]'
spaced = re.compile(f'{CJK} [A-Za-z0-9]|[A-Za-z0-9] {CJK}')
# Kana or kanji (not the middle dot ・, which has its own space), then a literal backslash and a
# letter (two backslashes in .strings, one in nibs).
tight_command = re.compile(r'[\u3040-\u30fa\u30fc-\u30ff\u3400-\u9fff](\\\\[A-Za-z]|\\[A-Za-z])')

def after_escape(text, match):
    """The letters before the space end a backslash escape: \\h or \\section in the text of a
    .strings file, where one backslash is written as two (a single one is an escape of the file)."""
    if not re.match('[A-Za-z0-9] ', match.group(0)):
        return False
    word = re.search(r'(\\+)[A-Za-z]+$', text[:match.start() + 1])
    return word is not None and len(word.group(1)) >= 2

def interface_files(language):
    for path in sorted((root / 'Resources/Interfaces' / f'{language}.lproj').rglob('*')):
        text = str(path)
        if 'TeXShopHelp' in text:
            continue
        if path.name.endswith('.strings') or path.name == 'designable.nib' or path.suffix == '.xib':
            yield path

def unescape(text):
    # .strings files may write characters as \Uxxxx.
    return re.sub(r'\\U([0-9a-fA-F]{4})', lambda m: chr(int(m.group(1), 16)), text)

def read(path):
    raw = path.read_bytes()
    return unescape(raw.decode('utf-16' if raw[:2] in (b'\xff\xfe', b'\xfe\xff') else 'utf-8'))

mutation = sys.argv[1] if len(sys.argv) > 1 else ''
failures, files = [], 0
for language in ('ja', 'zh_CN'):
    for path in interface_files(language):
        files += 1
        text = read(path)
        if mutation == 'spaced-menu' and language == 'ja' and path.parent.name == 'MainMenu.nib':
            text = text.replace('TeXShopを終了', 'TeXShop を終了')
        if mutation == 'spaced-chinese' and language == 'zh_CN' and path.name == 'Localizable.strings':
            text += '\n"Mutation" = "PDF 文件";'
        if mutation == 'spaced-after-code' and language == 'ja' and path.name == 'AdvancedFind.strings':
            text += '\n"Mutation" = "\\\\h ICU の説明";'
        if mutation == 'spaced-code-escape' and language == 'ja' and path.name == 'AdvancedFind.strings':
            text += '\n"Mutation" = "一行目\\n 二行目";'
        if mutation == 'spaced-escape' and language == 'zh_CN' and path.name == 'ToolbarItems.strings':
            text += unescape('\n"Mutation" = "TeXShop \\U6f14\\U793a";')
        if mutation == 'tight-command' and language == 'ja' and path.name == 'SettingsCategories.strings':
            text = text.replace('\u2009\\\\UTF', '\\\\UTF')
        if language == 'ja':
            for match in tight_command.finditer(text):
                if path.suffix == '.strings' and not match.group(1).startswith('\\\\'):
                    continue  # \\n and the like are escapes of the .strings file, not a backslash in the text
                line = text.count('\n', 0, match.start()) + 1
                failures.append(f'{path.relative_to(root)}:{line}: no thin space before a TeX command: {text[max(0, match.start() - 12):match.end() + 12]!r}')
        for match in spaced.finditer(text):
            if path.suffix == '.strings' and after_escape(text, match):
                continue
            if '.keywords" = ' in text[text.rfind('\n', 0, match.start()) + 1:match.start()]:
                continue  # words that Search Settings finds, never shown, separated by spaces
            line = text.count('\n', 0, match.start()) + 1
            failures.append(f'{path.relative_to(root)}:{line}: {text[max(0, match.start() - 12):match.end() + 12]!r}')

# Compiled nibs carry the same titles; some exist only in compiled form.
import plistlib
compiled = 0
for language in ('ja', 'zh_CN'):
    for path in sorted((root / 'Resources/Interfaces' / f'{language}.lproj').rglob('*.nib')):
        if path.is_dir() or 'TeXShopHelp' in path.parts:
            continue
        data = path.read_bytes()
        compiled += 1
        if data.startswith(b'bplist'):
            texts = [o for o in plistlib.loads(data)['$objects'] if isinstance(o, str)]
        else:
            texts = [data.decode('utf-8', 'ignore')]
        if mutation == 'spaced-compiled' and language == 'zh_CN' and path.parent.name == 'MainMenu.nib' and path.name == 'keyedobjects.nib':
            texts.append('TeXShop 演示')
        for text in texts:
            for match in spaced.finditer(text):
                failures.append(f'{path.relative_to(root)}: {text[max(0, match.start() - 12):match.end() + 12]!r}')
# 33 since Movie.nib went with TeXShop Demos (#43); 31 since MainMenu.nib has no
# keyedobjects-110000.nib (the stationery panel left it); 26 since the unused FindPanel.nib and
# Preferences.nib went.
assert compiled >= 26, compiled

# The Japanese help lost the same spaces where it quotes the interface (checked by
# check-settings-guidance.py). The help uses the system font of its stylesheet; a font
# name a page still gives is a name, not text, and must name a font.
import json, subprocess
help_pages, font_names = 0, set()
for path in sorted((root / 'Resources/Interfaces/ja.lproj/TeXShopHelp').rglob('*.htm*')):
    raw = path.read_bytes()
    page = raw.decode('utf-8')
    if mutation == 'help-font' and path.name == 'basic_j_ptex.htm':
        page = page.replace('</h1>', '</h1><p style="font-family: ヒラギノ角ゴPro W3">x</p>', 1)
    help_pages += 1
    for value in re.findall(r'face="([^"]*)"|font-family:\s*([^;"}]*)', page, re.I):
        font_names.update(name.strip(" '") for name in ''.join(value).split(','))
    for value in re.findall(r'<meta\s+name="Apple(?:SearchResults)?Font"\s+content="([^"]*)"', page, re.I):
        font_names.update(name.strip(" '") for name in value.split(','))
assert help_pages > 60, help_pages
japanese_fonts = sorted(name for name in font_names if not name.isascii())
probe = 'ObjC.import("AppKit");JSON.stringify(%s.filter(n => $.NSFont.fontWithNameSize(n, 12).isNil()))' % json.dumps(japanese_fonts, ensure_ascii=False)
missing = json.loads(subprocess.run(['osascript', '-l', 'JavaScript', '-e', probe], capture_output=True, text=True, check=True).stdout)
failures += [f'help font name that names no font: {name!r}' for name in missing]

# Korean keeps its word spacing.
korean = read(root / 'Resources/Interfaces/ko.lproj/SettingsCategories.strings')
assert re.search('[A-Za-z0-9] [가-힯]', korean), 'Korean interface text keeps spaces between words'
assert files > 40, files

if mutation:
    if not failures:
        raise SystemExit(f'FAIL: mutation {mutation} was not detected')
    print('detected mutation', mutation)
elif failures:
    raise SystemExit('Space between CJK and Latin text:\n' + '\n'.join(failures))
else:
    print(f'PASS: {files} Japanese and Chinese interface sources and {compiled} compiled nibs have no space between CJK and Latin text; the {help_pages} Japanese help pages name existing fonts; Korean keeps word spacing')
