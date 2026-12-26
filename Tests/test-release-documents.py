#!/usr/bin/env python3
"""Check release-document Markdown boundaries without invoking TeX."""
import html
import importlib.util
import re
from pathlib import Path
import sys
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location(
    'release_documents', Path(__file__).resolve().parents[1] / 'Scripts/build-release-documents.py')
documents = importlib.util.module_from_spec(spec)
spec.loader.exec_module(documents)


ROOT = Path(__file__).resolve().parents[1]


def plain_markdown(text):
    text = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', text).replace('`', '').replace('**', '')
    text = re.sub(r'\\([\[\]])', r'\1', text)
    return re.sub(r'\s+', ' ', text).strip().replace('’', "'")


def plain_html(text):
    # Apostrophes count alike, typographic or straight, in the notes and on the pages.
    return re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', text))).replace('’', "'")


class ReleaseDocuments(unittest.TestCase):
    def test_bundled_documents_have_the_version_of_the_newest_notes(self):
        # None of them changes by itself when a release is prepared.
        version = max((path.stem for path in (ROOT / 'Documentation/Releases').glob('[0-9]*.md') if '-' not in path.stem),
                      key=lambda text: [int(part) for part in text.split('.')])
        sources = ROOT / 'DocumentSources'
        pages = ROOT / 'Resources/Interfaces/en.lproj/TeXShopHelp/pgs'
        for path, text in ((sources / 'Manual Source/Manual.tex', rf'\title{{TeXShop Manual \\ Version {version}}}'),
                           (sources / 'Manual Source/Manual.tex', f'This manual describes TeXShop {version},'),
                           (sources / 'First Steps Source/About-This-Release/About This Release.tex', rf'\title{{About TeXShop {version}}}'),
                           (sources / 'ChangesDocument/Changes.tex', rf'\section{{TeXShop {version}}}'),
                           (pages / 'whatisnew.htm', f'TeXShop Changes {version}<')):
            with self.subTest(document=path.name, text=text):
                self.assertIn(text, path.read_text(encoding='utf-8'))

    def test_hand_written_copies_contain_every_item(self):
        # The web pages are written by hand; each item of the Markdown notes
        # must appear in the copy of the same language. The What's New help
        # page is a selection and leaves the smaller fixes out.
        copies = {
            'Documentation/Releases/6.00.md': ['website/release-notes.html'],
            'Documentation/Releases/6.00-ja.md': ['website/release-notes-ja.html'],
            'Documentation/Releases/6.01.md': ['website/release-notes.html'],
            'Documentation/Releases/6.01-ja.md': ['website/release-notes-ja.html'],
            'Documentation/Releases/6.02.md': ['website/release-notes.html'],
            'Documentation/Releases/6.02-ja.md': ['website/release-notes-ja.html'],
        }
        for notes, pages in copies.items():
            items = [plain_markdown(line[2:]) for line in (ROOT / notes).read_text().splitlines() if line.startswith('- ')]
            self.assertTrue(items, notes)
            for page in pages:
                # A source tree without the web site, such as the in-house
                # TetsuTeXShop, has nothing to check here.
                if page.startswith('website/') and not (ROOT / 'website').is_dir():
                    continue
                text = plain_html((ROOT / page).read_text())
                missing = [item[:80] for item in items if item not in text]
                self.assertEqual(missing, [], page)

    def test_pages_have_no_item_missing_from_the_notes(self):
        # The other way round: an item written on a page of a release in
        # Markdown is also in its notes, which Changes and the update feed use.
        if not (ROOT / 'website').is_dir():
            return
        for version in ('6.00', '6.01', '6.02'):
            for suffix, page in (('', 'website/release-notes.html'), ('-ja', 'website/release-notes-ja.html')):
                notes = plain_markdown((ROOT / f'Documentation/Releases/{version}{suffix}.md').read_text())
                text = (ROOT / page).read_text()
                article = re.search(rf'<article id="v{re.escape(version)}">(.*?)</article>', text, re.S)
                self.assertIsNotNone(article, (page, version))
                # The text of an item, without the pictures (and their captions) after it. The items of a list inside it are items of their own.
                items = [plain_html(re.split(r'<figure\b', item)[0]).strip()
                         for item in re.findall(r'<li>(.*?)(?=</li>|<ul\b)', article.group(1), re.S)]
                self.assertTrue(items, (page, version))
                missing = [item[:80] for item in items if item not in notes]
                self.assertEqual(missing, [], (page, version))

    def test_sentence_punctuation_is_outside_url(self):
        self.assertEqual(documents.inline('See https://texshop.app/.'),
                         r'See \url{https://texshop.app/}.')
        self.assertEqual(documents.inline('(https://example.org/a(b)).'),
                         r'(\url{https://example.org/a(b)}).')

    def test_code_is_literal_and_bold_is_formatted(self):
        self.assertEqual(documents.inline('**Fix:** `a_b * [x]`'),
                         r'\textbf{Fix:} \texttt{a\_b * [x]}')

    def test_escaped_brackets_are_shown(self):
        self.assertEqual(documents.inline('**Keys:** Control-Command-\\] and Control-Command-\\[.'),
                         r'\textbf{Keys:} Control-Command-] and Control-Command-[.')

    def test_unsupported_markdown_is_rejected(self):
        for text in ('[site](texshop.app)', '[site](https://example.org/a%20b)', '*emphasis*', '_emphasis_',
                     '**[site](https://texshop.app/)**', '  - nested', '- item\n    - nested', '- item\n  - nested\n    - deeper', '- item\n\n  - nested',
                     '- item\n  - 1. ordered', '- item\n  - ### heading', '- item\n  - - deeper', '- 1. ordered', '- -\tdeeper', '- item\n  - 1.\tordered', '-\titem', '- # heading', '- > quote',
                     '### Subheading', '1. ordered', '> quote', '```code```',
                     '| a | b |', '<!-- hidden -->', '**unclosed', 'text  ',
                     'https://example.org/{unsafe}'):
            with self.subTest(text=text), self.assertRaises(ValueError):
                documents.markdown(text)

    def test_links_to_issues_and_pull_requests(self):
        self.assertEqual(
            documents.inline('Fixed ([#8](https://github.com/TeXShopProject/TeXShop/issues/8)).'),
            r'Fixed (\href{https://github.com/TeXShopProject/TeXShop/issues/8}{\#8}).')
        self.assertEqual(
            documents.inline('From ddd3h in [PR #1](https://github.com/TeXShopProject/TeXShop/pull/1).'),
            r'From ddd3h in \href{https://github.com/TeXShopProject/TeXShop/pull/1}{PR \#1}.')

    def test_a_list_inside_an_item(self):
        begin, end = r'\begin{itemize}', r'\end{itemize}'
        self.assertEqual(documents.markdown('- One\n  - A\n  - B\n- Two\n').split('\n'),
                         [begin, r'\item One', begin, r'\item A', r'\item B', end, r'\item Two', end])
        self.assertEqual(documents.markdown('- One\n  - A\n\nNext.').split('\n')[-5:],
                         [end, end, '', 'Next.', ''])

    def test_lists_close_before_following_paragraph(self):
        result = documents.markdown('# TeXShop 6.00\n\n- One\n- Two\n\nNext paragraph.')
        self.assertEqual(result.count(r'\begin{itemize}'), 1)
        self.assertEqual(result.count(r'\end{itemize}'), 1)
        self.assertLess(result.index(r'\end{itemize}'), result.index('Next paragraph.'))

    def test_draft_status_and_unicode(self):
        result = documents.markdown('<!-- release-status: draft -->\nSettings → Source’s options.')
        self.assertIn('Release preparation; not yet published.', result)
        self.assertIn(r'Settings \(\rightarrow\) Source’s options.', result)


if __name__ == '__main__':
    unittest.main()
