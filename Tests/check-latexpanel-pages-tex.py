#!/usr/bin/env python3
"""The pages of the LaTeX Panel that TeXShop comes with (Resources/LaTeXPanel/Pages), checked with TeX (skipped without
TeX Live): what each button of "plain TeX" inserts is typeset alone in a plain TeX document by pdfTeX, XeTeX and LuaTeX,
with a selected text and without one, with no error, overfull box or missing character. What the user fills in (#INS# and
the marks) is filled in as a user would.

--tex DIR: the bin folder of TeX Live (default /Applications/TeXLive/2026/bin/universal-darwin).
--mutations: check that a button with an unknown command and one of LaTeX are found."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import argparse
import json
import re
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
PAGE = root / 'Resources/LaTeXPanel/Pages/plain TeX.json'
# The command a button is of, where its title is not it.
COMMAND = {'section': '\\beginsection', 'no folio': '\\nopagenumbers', '\\mag': '\\magnification'}
TYPED = {'\\font': 'big', '\\vskip': '12', '\\hskip': '12', '\\parindent': '12', '\\pageno': '5', '\\magnification': '1',
         '\\input': 'other', '\\eqno': '1', '\\footnote': '*', '\\item': '1.', '\\itemitem': 'a)'}
SELECTED = {'\\eqno': '1', '\\input': 'other'}
MATH = {'\\over', '\\cases', '\\eqalign', '\\eqno'}
# What begins a paragraph or stands between two.
VERTICAL = {'\\beginsection', '\\item', '\\itemitem', '\\halign', '\\centerline', '\\leftline', '\\rightline', '\\line'}


def document(shape, selected):
    """The document of a button, or None without a place for the selected text."""
    content = shape['content']
    if selected and '#SEL#' not in content:
        return None
    command = COMMAND.get(shape['title'], shape['title'])
    typed = TYPED.get(command, 'x' if command in MATH else 'Typed')
    text = content.replace('#SEL#', SELECTED.get(command, 'Selected') if selected else '')
    text = text.replace('#INS#', '' if selected and '#SEL##INS#' in content else typed).replace('•', '2')
    if command in MATH:
        text = '$$x=' + text + '$$\n'
    before = '' if command == '\\magnification' else 'Before text.\n' + ('\n' if command in VERTICAL else '')
    after = '' if command == '\\bye' else '\nAfter text. \\vfill\\eject Next page.\\bye\n'
    return before + text + after


def typeset(folder, engine, source):
    folder.mkdir()
    (folder / 'test.tex').write_text(source, encoding='utf-8')
    (folder / 'other.tex').write_text('Another file.\n')
    result = subprocess.run([str(engine), '-no-shell-escape', '-interaction=nonstopmode', 'test'], cwd=folder, capture_output=True, timeout=60)
    log = (folder / 'test.log').read_text(errors='replace')
    found = re.findall(r'^!.*|^Overfull.*|^Missing character.*', log, re.M)
    if not (folder / 'test.pdf').exists():
        found.append('no PDF')
    return found or (['status %d' % result.returncode] if result.returncode else [])


def check(shapes, bin_folder):
    with tempfile.TemporaryDirectory(prefix='texshop-pages-tex-') as tmp:
        jobs = [(engine, index, shape, selected, source) for engine in ('pdftex', 'xetex', 'luatex') for index, shape in enumerate(shapes)
                for selected in (False, True) for source in [document(shape, selected)] if source is not None]
        with ThreadPoolExecutor(6) as pool:
            found = list(pool.map(lambda j: typeset(Path(tmp) / ('%s-%d-%d' % (j[0], j[1], j[3])), bin_folder / j[0], j[4]), jobs))
    return len(jobs), ['%s with %s%s: %s' % (j[2]['title'], j[0], ', selected text' if j[3] else '', f) for j, f in zip(jobs, found) if f]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--tex', type=Path, default=Path('/Applications/TeXLive/2026/bin/universal-darwin'))
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    if not all((args.tex / engine).exists() for engine in ('pdftex', 'xetex', 'luatex')):
        print('SKIP: no TeX Live in %s' % args.tex)
        return
    shapes = [s for b in json.loads(PAGE.read_text(encoding='utf-8'))['buttons'] for s in b['shapes']]
    if args.mutations:
        for shape in ({'title': '\\bfx', 'content': '{\\bfx #SEL##INS#}'}, {'title': '\\frac', 'content': '$\\frac{#SEL##INS#}{•}$'}):
            count, failures = check([shape], args.tex)
            assert len(failures) == count, 'mutation went unnoticed: ' + shape['title']
            print('DETECTED %s: %s' % (shape['title'], failures[0]))
        return
    count, failures = check(shapes, args.tex)
    if failures:
        sys.exit('FAIL: ' + '\nFAIL: '.join(failures))
    print('PASS: %d buttons of plain TeX typeset in %d documents by pdfTeX, XeTeX and LuaTeX' % (len(shapes), count))


if __name__ == '__main__':
    main()
