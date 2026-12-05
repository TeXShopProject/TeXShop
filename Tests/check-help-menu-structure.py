#!/usr/bin/env python3
"""The Help menu has the same structure in every language.

In 6.00 the Help menu starts with TeXShop Help (named as Apple names an application's help in each
language), the manual and First Steps, then the guides to TeXShop features (the quick start guide to
command completion first, then its full document), the TeX documentation with George
Grätzer's Short Course, the notes of the release, and an Older Documents submenu with the documents written for
earlier versions by Herbert Schulz, Michael Sharpe and Richard Koch. Spell checking and the differences between
key bindings, macros and command completion are pages of TeXShop Help, not items of their own. Short Course Supplements --> Desktop, which copied the files of the 4th edition
next to the 5th edition of the Short Course, is gone with its files. Items that open a document only in
English say so in every language, in the same words for every item of a language. The menu is the
application's Help menu (systemMenu="help"), so macOS adds its search field. Reads the nibs and sources only.
With --mutation NAME the harness checks a mutated copy and must fail; --mutations runs them all."""
from pathlib import Path
import re
import subprocess
import sys
from mutation_outcome import not_made, report

root = Path(__file__).resolve().parents[1]
TOP = ['showHelp', 'displayManual', 'displayGettingStartedTeXShop', '-', 'displayCommandCompletionQuickStart', 'displayCommandCompletionDocumentation',
       'displayCommentLines',
       'displayFileEncoding', 'displayHTMLHelp', '-', 'displayHelpForPackage', 'displayTeXLiveDocumentation', 'SHORT', '-', 'displayThisRelease',
       'displayChanges', '-', 'OLDER']
# TeXShop Help as Apple names an application's help in each language, and the Older Documents submenu.
HELP = {'Base': 'TeXShop Help', 'ja': 'TeXShopヘルプ', 'de': 'TeXShop-Hilfe', 'es': 'Ayuda de TeXShop', 'fr': 'Aide TeXShop',
        'it': 'Aiuto di TeXShop', 'ko': 'TeXShop 도움말', 'nl': 'TeXShop Help', 'pt': 'Ajuda do TeXShop', 'pt-PT': 'Ajuda do TeXShop',
        'ro': 'Ajutor TeXShop', 'zh_CN': 'TeXShop帮助'}
OLDER_TITLE = {'Base': 'Older Documents', 'ja': '過去の資料', 'de': 'Ältere Dokumente', 'es': 'Documentos antiguos',
               'fr': 'Documents plus anciens', 'it': 'Documenti meno recenti', 'ko': '지난 자료', 'nl': 'Oudere documenten',
               'pt': 'Documentos antigos', 'pt-PT': 'Documentos antigos', 'ro': 'Documente mai vechi', 'zh_CN': '早期文档'}
OLDER = ['displayTipsandTricks', 'displayRecentTeXFonts', 'displayNotesonApplescript', '-',
         'displayGettingStartedXeTeX', 'displayGettingStartedLatex']
# George Grätzer's Short Course: the course, all symbol tables, then each table of the math and the text symbols in
# the order of the book (Appendix B, Appendix C).
SHORT = ['displayShortCourse', 'displayTables', '-', 'displayHG', 'displayBinary', 'displayMoreBinary', 'displayNegatedBinary',
         'displayBinaryOperations', 'displayArrows', 'displayMiscSymbols', 'displayDelimiters', 'displayOperators',
         'displayLargeOperators', 'displayMathAccents', 'displayMathSpacing', '-', 'displayEuropean', 'displayTextAccents',
         'displayTextSizes', 'displayTextSymbols', 'displayTextSpacing']
MARK = {'de': ' (Englisch)', 'ja': '（英語）', 'ko': ' (영문)', 'es': ' (en inglés)', 'fr': ' (en anglais)',
        'it': ' (in inglese)', 'nl': ' (Engels)', 'pt': ' (em inglês)', 'pt-PT': ' (em inglês)',
        'ro': ' (în engleză)', 'zh_CN': '（英文）'}
ENGLISH_ONLY = {'displayThisRelease', 'displayChanges', 'displayTeXLiveDocumentation', 'displayGettingStartedTeXShop',
                'displayManual', 'displayHTMLHelp', 'displayCommandCompletionQuickStart', 'displayCommandCompletionDocumentation', 'displayFileEncoding', 'displayTipsandTricks',
                'displayCommentLines', 'displayRecentTeXFonts', 'displayNotesonApplescript', 'displayGettingStartedXeTeX',
                'displayGettingStartedLatex'}
# Documents a language has in its own words (TeX Live Documentation of pt-PT falls back to pt).
OWN = {'es': {'displayTeXLiveDocumentation'}, 'pt': {'displayTeXLiveDocumentation'}, 'pt-PT': {'displayTeXLiveDocumentation'},
       'fr': {'displayTeXLiveDocumentation', 'displayFileEncoding', 'displayTipsandTricks', 'displayCommandCompletionQuickStart'},
       'ja': {'displayCommandCompletionQuickStart', 'displayCommandCompletionDocumentation'}}
# Translations the Help menu opens from <lang>.lproj, under the name the English document has there.
TRANSLATIONS = {'ja': ['Command Completion Quick Start.pdf', 'Command Completion For TeXShop.pdf'],
                'fr': ['Command Completion Quick Start.pdf']}
MUTATIONS = {
    # The supplements item comes back in Base, after All Symbol Tables in the Short Course submenu.
    'supplements': ('Resources/Interfaces/Base.lproj/MainMenu.nib/designable.nib',
                    '<menuItem isSeparatorItem="YES" id="GrC-03-Sep"/>',
                    '<menuItem title="Short Course Supplements" id="719" identifier="TSShortcut.supplementsToDesktop:.0"><connections><action selector="supplementsToDesktop:" target="705" id="778"/></connections></menuItem>\n<menuItem isSeparatorItem="YES" id="GrC-03-Sep"/>'),
    # Japanese loses the English mark on Changes.
    'mark-missing': ('Resources/Interfaces/ja.lproj/MainMenu.nib/designable.nib', 'title="更新履歴（英語）"', 'title="更新履歴"'),
    # French marks its own command completion quick start as English.
    'fr-quick-start-marked': ('Resources/Interfaces/fr.lproj/MainMenu.nib/designable.nib', 'title="Démarrage rapide de la complétion des commandes"', 'title="Démarrage rapide de la complétion des commandes (en anglais)"'),
    # French marks its own Tips and Tricks as English.
    'mark-on-own': ('Resources/Interfaces/fr.lproj/MainMenu.nib/designable.nib', 'title="Trucs et astuces pour TeXShop"', 'title="Trucs et astuces pour TeXShop (en anglais)"'),
    # The English menu marks a document as English.
    'mark-in-english': ('Resources/Interfaces/Base.lproj/MainMenu.nib/designable.nib', 'title="TeXShop Manual"', 'title="TeXShop Manual (English)"'),
    # Korean loses the English mark on the command completion quick start.
    'quickstart-mark-missing': ('Resources/Interfaces/ko.lproj/MainMenu.nib/designable.nib', 'title="명령어 완성 빠른 시작 (영문)"', 'title="명령어 완성 빠른 시작"'),
    # Japanese marks its own full document on command completion as English.
    'ja-full-marked': ('Resources/Interfaces/ja.lproj/MainMenu.nib/designable.nib', 'title="コマンド補完詳細ドキュメント"', 'title="コマンド補完詳細ドキュメント（英語）"'),
    # The full document is looked up only in the TeXShop folder, so the Japanese translation is never opened.
    'full-no-translation': ('Sources/App/HelpDocuments.m', 'pathForResource:@"Command Completion For TeXShop" ofType:@"pdf"];', 'pathForResource:@"Command Completion For TeXShop" ofType:@"pdf" inDirectory:@"TeXShop/CommandCompletion"];'),
    # The project does not copy the Japanese full document.
    'ja-full-not-copied': ('TeXShop.xcodeproj/project.pbxproj', 'path = "ja.lproj/Command Completion For TeXShop.pdf"', 'path = "ja.lproj/Command Completion For TeXShop (old).pdf"'),
    # The Japanese full document has its file reference but is left out of the Resources build phase.
    'ja-full-not-in-resources': ('TeXShop.xcodeproj/project.pbxproj', '\t\t\t\tC0C0C009C0C0C0C0C0C0C0C0 /* Command Completion For TeXShop.pdf in Resources */,\n', ''),
    # The Japanese quick start leaves its variant group.
    'ja-quick-start-not-in-group': ('TeXShop.xcodeproj/project.pbxproj', '\t\t\t\tC0C0C006C0C0C0C0C0C0C0C0 /* ja */,\n', ''),
    # French takes the full document on command completion for its own, though it is in English.
    'fr-full-unmarked': ('Resources/Interfaces/fr.lproj/MainMenu.nib/designable.nib', 'title="Documentation complète de la complétion des commandes (en anglais)"', 'title="Documentation complète de la complétion des commandes"'),
    # The full document item is not connected to its action.
    'full-action': ('Resources/Interfaces/ja.lproj/MainMenu.nib/designable.nib', '<action selector="displayCommandCompletionDocumentation:"', '<action selector="displayCommandCompletionDocumentatio:"'),
    # The command completion quick start item is not connected to its action.
    'quickstart-action': ('Resources/Interfaces/de.lproj/MainMenu.nib/designable.nib', '<action selector="displayCommandCompletionQuickStart:"', '<action selector="displayCommandCompletionQuickStar:"'),
    # A symbol table leaves the Short Course.
    'table-missing': ('Resources/Interfaces/ja.lproj/MainMenu.nib/designable.nib', '<action selector="displayArrows:"', '<action selector="displayArrowz:"'),
    # The Short Course submenu loses its mark.
    'short-unmarked': ('Resources/Interfaces/de.lproj/MainMenu.nib/designable.nib', 'title="George Grätzers Kurzkurs (Englisch)" id="GrC-Mn-Itm"', 'title="George Grätzers Kurzkurs" id="GrC-Mn-Itm"'),
    # TeXShop Help keeps its former name.
    'help-panel-name': ('Resources/Interfaces/ja.lproj/MainMenu.nib/designable.nib', 'title="TeXShopヘルプ"', 'title="TeXShopヘルプパネル..."'),
    # Older Documents keeps its former Japanese name.
    'older-name': ('Resources/Interfaces/ja.lproj/MainMenu.nib/designable.nib', 'title="過去の資料" id="HlO-Dc-Mnu"', 'title="以前の資料" id="HlO-Dc-Mnu"'),
    # The release notes come first again.
    'release-first': ('Resources/Interfaces/Base.lproj/MainMenu.nib/designable.nib', '<action selector="showHelp:"', '<action selector="displayThisRelease:"'),
    # First Steps sends readers to the former Help Panel.
    'first-steps-panel': ('DocumentSources/First Steps Source/First Steps with TeXShop.tex', 'documentation in TeXShop Help under', 'documentation in the TeXShop Help Panel under'),
    # Spell Checking Help comes back as an item of its own.
    'spell-help-item': ('Sources/Editor/TSSpellSupport.m', '+ (void)installMenuItems\n{', '+ (void)installMenuItems\n{\n    // showSpellCheckingHelp:'),
    # The menu is not the application's Help menu.
    'not-help-menu': ('Resources/Interfaces/de.lproj/MainMenu.nib/designable.nib', 'systemMenu="help" ', ''),
}

failures = []


def check(ok, message):
    if not ok:
        failures.append(message)


def help_menu(text):
    """{'TOP', 'OLDER', 'SHORT'}: items as selectors or '-' ('OLDER'/'SHORT' for the submenus), {selector: title},
    {'OLDER'/'SHORT': submenu title}, and the attributes of the Help menu."""
    # A menu that is no longer the application Help menu is still found by TeXShop Help, its first
    # item, so that the check of its systemMenu attribute fails.
    a = text.find('systemMenu="help"')
    if a < 0:
        a = text.index('<action selector="showHelp:"')
    start = text.rfind('<menu key="submenu"', 0, a)
    head = text[start:text.index('>', start)]
    end = text.index('</menu>\n                </menuItem>\n            </items>', a)
    body = text[start:end]
    lists, titles, submenus, stack, last = {'TOP': [], 'OLDER': [], 'SHORT': []}, {}, {}, [], None
    for m in re.finditer(r'<menuItem (isSeparatorItem="YES")?[^>]*?(?:title="([^"]*)")?[^>]*>|<menu key="submenu"|</menu>|<action selector="(\w+):"', body):
        whole = m.group(0)
        current = stack[-1] if stack else 'TOP'
        if whole.startswith('<menu key="submenu"'):
            if m.start() > 0:
                stack.append(pending)
        elif whole == '</menu>':
            stack.pop()
        elif m.group(1):
            lists[current].append('-')
        elif whole.startswith('<menuItem'):
            last = m.group(2)
            pending = 'OLDER' if 'HlO-Dc-Mnu' in whole else 'SHORT' if 'GrC-Mn-Itm' in whole else None
            if pending:
                lists[current].append(pending)
                submenus[pending] = last
        elif m.group(3):
            lists[current].append(m.group(3))
            titles[m.group(3)] = (last, current)
    return lists, titles, submenus, head


def copied(project, lang, name):
    """The project copies <lang>.lproj/<name>: a file reference with that path is in a variant group named <name>,
    and a build file of that group is in the Resources build phase."""
    ref = re.search(r'\t\t(\w{24}) /\* [^*]+ \*/ = \{isa = PBXFileReference;[^\n]*path = "' + re.escape(f'{lang}.lproj/{name}') + '";', project)
    if not ref:
        return False
    group = re.search(r'\t\t(\w{24}) /\* ' + re.escape(name) + r' \*/ = \{\n\t\t\tisa = PBXVariantGroup;\n\t\t\tchildren = \(\n((?:\t\t\t\t\w{24} /\* [^*]+ \*/,\n)*)', project)
    if not group or ref.group(1) not in group.group(2):
        return False
    builds = re.findall(r'\t\t(\w{24}) /\* [^*]+ in Resources \*/ = \{isa = PBXBuildFile; fileRef = ' + group.group(1) + r' ', project)
    phases = re.findall(r'isa = PBXResourcesBuildPhase;.*?files = \((.*?)\);', project, re.S)
    return any(b in phase for b in builds for phase in phases)


def run(overrides):
    for nib in sorted((root / 'Resources/Interfaces').glob('*.lproj/MainMenu.nib/designable.nib')):
        name = nib.relative_to(root).as_posix()
        lang = nib.parts[-3][:-6]
        text = overrides.get(name) or nib.read_text(encoding='utf-8')
        lists, titles, submenus, head = help_menu(text)
        top, older, short = lists['TOP'], lists['OLDER'], lists['SHORT']
        check(top == TOP, f'{lang}: Help menu items {top}')
        check(older == OLDER, f'{lang}: Older Documents items {older}')
        check(short == SHORT, f'{lang}: Short Course items {short}')
        # The Short Course submenu is marked as English in its own title; its items are not.
        mark = MARK.get(lang)
        check((submenus.get('SHORT') or '').endswith(mark) if mark else not any(submenus.get('SHORT', '').endswith(m) for m in set(MARK.values()) | {' (English)'}),
              f"{lang}: the Short Course submenu {'is' if mark else 'is not'} marked: {submenus.get('SHORT')!r}")
        check('systemMenu="help"' in head, f'{lang}: the Help menu is the application Help menu')
        check(titles.get('showHelp', ('',))[0] == HELP[lang], f"{lang}: TeXShop Help is named {titles.get('showHelp', ('',))[0]!r}")
        check(submenus.get('OLDER') == OLDER_TITLE[lang], f"{lang}: Older Documents is named {submenus.get('OLDER')!r}")
        check('supplementsToDesktop' not in text, f'{lang}: Short Course Supplements is gone')
        for selector, (title, place) in titles.items():
            if place == 'SHORT':
                check(not any(title.endswith(m) for m in set(MARK.values()) | {' (English)'}), f'{lang}: {selector} in the Short Course is not marked: {title!r}')
                check(title and '\n' not in title, f'{lang}: {selector} has a title')
                continue
            check('\n' not in title and title == title.strip(), f'{lang}: {selector} title {title!r} has stray space')
            if lang == 'Base':
                # The English menu opens documents in its own language: no item carries a mark.
                check(not any(title.endswith(m) for m in set(MARK.values()) | {' (English)'}), f'Base: {selector} has a language mark: {title!r}')
                continue
            marked = title.endswith(MARK[lang])
            wanted = selector in ENGLISH_ONLY and selector not in OWN.get(lang, set())
            check(marked == wanted, f'{lang}: {selector} {"needs" if wanted else "must not have"} the English mark: {title!r}')
            others = [m for l, m in MARK.items() if m != MARK[lang] and title.endswith(m)]
            check(not others, f'{lang}: {selector} has the mark of another language: {title!r}')
    sources = (overrides.get('Sources/App/HelpDocuments.m') or (root / 'Sources/App/HelpDocuments.m').read_text()) + (root / 'Sources/App/HelpDocuments.h').read_text()
    project = overrides.get('TeXShop.xcodeproj/project.pbxproj') or (root / 'TeXShop.xcodeproj/project.pbxproj').read_text()
    # The full document is looked up first in the language TeXShop runs in, then in the TeXShop folder.
    check('pathForResource:@"Command Completion For TeXShop" ofType:@"pdf"];' in sources,
          'the full document on command completion is looked up in the language TeXShop runs in first')
    for lang, names in TRANSLATIONS.items():
        for name in names:
            check((root / f'Resources/Interfaces/{lang}.lproj/{name}').is_file(), f'{lang}.lproj has {name}')
            check(copied(project, lang, name), f'the project copies {lang}.lproj/{name}')
    # No other language has a translation the Help menu would open in place of the English document.
    for path in (root / 'Resources/Interfaces').glob('*.lproj/Command Completion*.pdf'):
        lang = path.parent.name[:-6]
        check(lang in ('Base', 'en') or path.name in TRANSLATIONS.get(lang, []), f'{path.relative_to(root)} is not a known translation')
    spell = overrides.get('Sources/Editor/TSSpellSupport.m') or (root / 'Sources/Editor/TSSpellSupport.m').read_text()
    check('showSpellCheckingHelp' not in spell and 'SpellCheckingHelp' not in spell, 'spell checking has no Help menu item or window of its own')
    check(not list((root / 'Resources/TeXShop/SpellCheck').glob('SpellCheckingHelp*.html')), 'the separate spell checking help pages are removed')
    check('displayTeXShopConfusion' not in sources, 'HelpDocuments has no displayTeXShopConfusion:')
    check('pathForResource:@"Command Completion For TeXShop" ofType:@"pdf" inDirectory:@"TeXShop/CommandCompletion"' in sources
          and (root / 'Resources/TeXShop/CommandCompletion/Command Completion For TeXShop.pdf').is_file(),
          'the full document on command completion opens from the TeXShop folder in the application')
    check(not list((root / 'Resources/Interfaces').glob('*.lproj/TeXShop Feature Confusion.pdf')), 'TeXShop Feature Confusion is removed')
    check('Feature Confusion' not in (root / 'TeXShop.xcodeproj/project.pbxproj').read_text(), 'the project no longer copies TeXShop Feature Confusion')
    # Current documents opened from the Help menu name TeXShop Help by its menu name, not the former Help Panel.
    for doc in ('DocumentSources/First Steps Source/First Steps with TeXShop.tex', 'DocumentSources/CommentLinesRevised/CommentLines.tex',
                'DocumentSources/Manual Source/Manual.tex'):
        text = overrides.get(doc) or (root / doc).read_text(errors='replace')
        check('Help Panel' not in text, f'{doc} names TeXShop Help, not the Help Panel')
    check('supplementsToDesktop' not in sources, 'HelpDocuments has no supplementsToDesktop:')
    check(not (root / 'Resources/Course Supplements').exists(), 'the 4th edition supplements are removed')
    check('Course Supplements' not in (root / 'TeXShop.xcodeproj/project.pbxproj').read_text(), 'the project no longer copies the supplements')


def main():
    args = sys.argv[1:]
    if args == ['--mutations']:
        bad = [name for name in MUTATIONS
               if not report(name, subprocess.run([sys.executable, __file__, '--mutation', name], capture_output=True, text=True))]
        sys.exit(1 if bad else 0)
    overrides = {}
    if args[:1] == ['--mutation']:
        path, old, new = MUTATIONS[args[1]]
        text = (root / path).read_text(encoding='utf-8')
        if text.count(old) != 1:
            not_made(args[1], f'{text.count(old)} places for the text to change in {path}')
        overrides[path] = text.replace(old, new, 1)
    run(overrides)
    if failures:
        for f in failures:
            print('FAIL:', f)
        sys.exit(1)
    print('PASS: 12 Help menus: TeXShop Help first, then the TeXShop documents, the TeX documentation, the release notes and Older Documents; English marks; no separate spell checking or feature confusion items; Help menu of the application')


if __name__ == '__main__':
    main()
