#!/usr/bin/env python3
"""Preview › Combine Spreads (#81) combines pages exactly as they are seen now.

Builds Tests/SpreadCombineProbe.m with Sources/Preview/TSSpreadCombine.m (the code the app runs),
makes test PDFs with pdftex -ini (pages of different sizes, /Rotate 0, 90, 180 and 270, CropBoxes),
and for each case writes the pdfTeX source as the app does, runs pdfTeX on it and checks the result
against what PDFKit shows:
- each placed page against PDFKit's own drawing of the page in the box shown at the turn shown
  (file /Rotate and TeXShop's turn), one pixel a point, so that a shift of a point fails;
- the rest of each sheet white;
- the pairs and their left to right order against a two-page PDFView.
Cases: side by side and top to bottom, with and without a cover, left to right and right to left,
every file /Rotate with every TeXShop turn, the CropBox and the MediaBox shown, all pairs and one.
Mutations of the written source (a page moved by 1 bp, a clip 1 bp short, TeXShop's turn left out,
the order of a pair swapped) must fail.

Needs pdftex (TeX Live). Prints PASS or FAIL lines; exits 1 on failure.
"""
import os, re, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from threading import Lock

ROOT = Path(__file__).resolve().parent.parent
PREVIEW = ROOT / 'Sources/Preview'

# (width, height, /Rotate, CropBox inset (left, bottom, right, top) or None, fill colour)
PAGES = [
    (420, 595, 0, None, (0.9, 0.45, 0.45)),
    (595, 842, 90, (20, 30, 40, 10), (0.45, 0.45, 0.9)),
    (842, 595, 180, None, (0.45, 0.8, 0.45)),
    (283, 425, 270, (15, 5, 25, 35), (0.85, 0.7, 0.3)),
    (425, 850, 0, (0, 0, 60, 0), (0.7, 0.45, 0.85)),
    (516, 729, 90, None, (0.4, 0.75, 0.75)),
    (340, 340, 270, (10, 10, 10, 10), (0.75, 0.55, 0.45)),
    (500, 300, 180, (30, 20, 10, 40), (0.6, 0.6, 0.6)),
    (360, 480, 90, (-30, 40, -20, -25), (0.55, 0.7, 0.9)),   # a CropBox running past the MediaBox on three sides
]


def source_tex(pages):
    out = [r'\catcode`\{=1 \catcode`\}=2', r'\pdfoutput=1 \pdfminorversion=7 \pdfcompresslevel=0',
           r'\pdfhorigin=0pt \pdfvorigin=0pt \pdfmapfile{}']
    for w, h, rot, crop, (r, g, b) in pages:
        draw = [f'{r} {g} {b} rg 0 0 {w} {h} re f', '0.15 G 0.4 w']
        for x in range(0, w, 10):
            draw.append(f'{x} 0 m {x} {h} l')
        for y in range(0, h, 10):
            draw.append(f'0 {y} m {w} {y} l')
        draw.append('S 0 G 1.5 w 0 0 m %d %d l S' % (w, h))
        draw.append(f'0 g 6 {h - 30} 24 24 re f')                    # black square at the top left
        draw.append(f'1 0 0 rg {w - 6} 6 m {w - 40} 6 l {w - 6} 40 l f')  # red triangle at the bottom right
        draw.append(f'0 0 1 rg {w / 2 - 3} {h - 12} 6 12 re f')      # blue tick at the top middle
        attrs = f'/Rotate {rot}'
        if crop:
            l, bt, rt, tp = crop
            attrs += f' /CropBox [{l} {bt} {w - rt} {h - tp}]'
        out.append(rf'\pdfpagewidth={w}bp \pdfpageheight={h}bp \pdfpageattr{{{attrs}}}')
        out.append(r'\shipout\hbox{\pdfliteral page{' + ' '.join(draw) + '}}')
    out.append(r'\end')
    return '\n'.join(out) + '\n'


def run(cmd, cwd, env=None):
    return subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True, timeout=300)


def pdftex(job_dir, name):
    env = {'PATH': os.environ['PATH'], 'HOME': str(job_dir), 'TMPDIR': str(job_dir) + '/', 'LANG': 'C'}
    return run(['pdftex', '-ini', '-interaction=nonstopmode', '-halt-on-error', '-no-shell-escape', f'./{name}'], job_dir, env)


def main():
    if not shutil.which('pdftex'):
        print('FAIL: pdftex is not on PATH')
        return 1
    failures = 0
    with tempfile.TemporaryDirectory(prefix='combine-spreads-') as temp:
        temp = Path(temp)
        probe = temp / 'probe'
        built = run(['clang', '-fobjc-arc', '-Wall', '-Werror', '-I', str(PREVIEW), str(ROOT / 'Tests/SpreadCombineProbe.m'),
                     str(PREVIEW / 'TSSpreadCombine.m'), str(PREVIEW / 'TSSpreadCombineUI.m'), '-framework', 'Cocoa', '-framework', 'Quartz', '-o', str(probe)], temp)
        if built.returncode:
            print('FAIL: the probe did not build\n' + built.stderr[-3000:])
            return 1
        (temp / 'src.tex').write_text(source_tex(PAGES))
        made = pdftex(temp, 'src.tex')
        source = temp / 'src.pdf'
        if made.returncode or not source.exists():
            print('FAIL: the test PDF was not made\n' + made.stdout[-2000:])
            return 1
        n = len(PAGES)
        turn_sets = [','.join(str(((i + k) % 4) * 90) for i in range(n)) for k in range(4)]
        cases = []
        for direction in ('lr', 'tb'):
            for cover in ('0', '1'):
                for rtl in ('0', '1'):
                    for k, turns in enumerate(turn_sets):
                        for box in ('crop', 'media'):
                            cases.append((direction, cover, rtl, box, turns, 'all'))
        cases += [('lr', '1', '0', 'crop', turn_sets[1], '2'), ('tb', '0', '1', 'crop', turn_sets[2], '1')]
        counter = 0
        lock = Lock()

        def combine(case, mutate=None, written=False):
            nonlocal counter
            with lock:
                counter += 1
                number = counter
            direction, cover, rtl, box, turns, pair = case
            job = temp / f'job{number}'
            job.mkdir()
            shutil.copy(source, job / 'source.pdf')
            env = dict(os.environ, COMBINE_WRITTEN='1') if written else None
            r = run([str(probe), 'make', str(job / 'source.pdf'), direction, cover, rtl, box, turns, pair,
                     str(job / 'input.pdf'), str(job / 'job.tex'), str(job / 'layout.json')], job, env)
            if r.returncode:
                return f'make: {r.stdout.strip()} {r.stderr.strip()}'
            if mutate:
                text = (job / 'job.tex').read_text()
                changed = mutate(text)
                if changed == text:
                    return 'mutation did not apply'
                (job / 'job.tex').write_text(changed)
                if changed.count('\\shipout') < text.count('\\shipout'):
                    # A pair left out of the layout as well: the layout is no guide to what must be there.
                    layout = __import__('json').loads((job / 'layout.json').read_text())
                    (job / 'layout.json').write_text(__import__('json').dumps(layout[:-1]))
            t = pdftex(job, 'job.tex')
            if t.returncode or not (job / 'job.pdf').exists():
                return 'pdftex: ' + '\n'.join(l for l in t.stdout.splitlines() if l.startswith('!'))[:300]
            progress = re.findall(r'^TSCOMBINE (\d+)$', t.stdout, re.M)
            sheets = len(__import__('json').loads((job / 'layout.json').read_text()))
            if [int(x) for x in progress] != list(range(1, sheets + 1)):
                return f'progress lines {progress}, {sheets} sheets'
            v = run([str(probe), 'verify', str(job / 'source.pdf'), str(job / 'job.pdf'), str(job / 'layout.json'), box, turns,
                     direction, cover, rtl, pair], job)
            return None if v.returncode == 0 else v.stdout.strip()[-600:]

        passed = 0
        # As the app does with the file the Preview read; the last ones with the PDF written by PDFKit.
        work = [(case, False) for case in cases] + [(case, True) for case in cases[::9]]
        with ThreadPoolExecutor(max_workers=4) as pool:
            problems = list(pool.map(lambda w: combine(w[0], None, w[1]), work))
        for (case, written), problem in zip(work, problems):
            if problem:
                failures += 1
                print('FAIL', ' '.join(case), 'written by PDFKit' if written else '', '\n   ', problem.replace('\n', '\n    '))
            else:
                passed += 1
        print(f'{passed} of {len(work)} cases combine the pages as they are seen')

        def shift(text):   # the first placement moved by 1 bp
            return re.sub(r'(re W n \S+ \S+ \S+ \S+ )(\S+)', lambda m: m.group(1) + f'{float(m.group(2)) + 1:.5f}', text, count=1)

        def clip_short(text):   # the first clip 1 bp narrower
            return re.sub(r'(q \S+ \S+ )(\S+)( \S+ re W n)', lambda m: m.group(1) + f'{float(m.group(2)) - 1:.5f}' + m.group(3), text, count=1)

        def swap_pair(text):   # the two pages of the first sheet with two pages trade places
            m = re.search(r'\\shipout\\vbox to \S+\{\\vss\\hbox to \S+\{(\\TSplace\{.*?\\box1\\pdfliteral page\{Q\}\})(\\TSplace\{.*?\\box2\\pdfliteral page\{Q\}\})', text)
            if not m:
                return text
            a, b = m.group(1), m.group(2)
            a2 = a.replace('\\box1', '\\box2')
            b2 = b.replace('\\box2', '\\box1')
            return text[:m.start(1)] + a2 + b2 + text[m.end(2):]

        def drop_last_pair(text):   # the last sheet left out
            i = text.rfind('\\pdfpagewidth=')
            j = text.rfind('\\end')
            return text[:i] + text[j:] if i > 0 else text

        def black_line_in_space(text):   # a black line 1 bp wide in the space beside the cover
            return text.replace('\\shipout\\vbox to', '\\shipout\\vbox to', 1).replace(
                '\\hss}}\n\\immediate', '\\pdfliteral page{0 g 419 0 1 595 re f}\\hss}}\n\\immediate', 1)

        def black_spot(text):   # a black square of 10 bp inside a page
            return text.replace('\\hss}}\n\\immediate', '\\pdfliteral page{0 g 500 300 10 10 re f}\\hss}}\n\\immediate', 1)

        def small_spot(text):   # a black square of 5 bp inside a page
            return text.replace('\\hss}}\n\\immediate', '\\pdfliteral page{0 g 500 300 5 5 re f}\\hss}}\n\\immediate', 1)

        mutations = [('a black spot of 5 bp inside a page', ('lr', '0', '0', 'media', ','.join(['0'] * 9), 'all'), small_spot),
                     ('a black line in the space beside the cover', ('lr', '1', '0', 'media', ','.join(['0'] * 9), 'all'), black_line_in_space),
                     ('a black spot inside a page', ('lr', '0', '0', 'media', ','.join(['0'] * 9), 'all'), black_spot),
                     ('a pair left out', ('lr', '1', '0', 'crop', turn_sets[3], 'all'), drop_last_pair),
                     ('a page moved by 1 bp', ('lr', '0', '0', 'crop', turn_sets[0], 'all'), shift),
                     ('a clip 1 bp short', ('tb', '1', '0', 'crop', turn_sets[1], 'all'), clip_short),
                     ('the pages of a pair swapped', ('lr', '0', '0', 'media', turn_sets[2], 'all'), swap_pair)]
        for name, case, mutate in mutations:
            problem = combine(case, mutate)
            # Caught by a check of the probe, not by pdfTeX or a failure elsewhere.
            if problem is None or problem == 'mutation did not apply' or 'FAIL' not in problem:
                failures += 1
                print(f'FAIL: mutation not detected: {name} ({problem or "passed"})')
            else:
                print(f'mutation detected: {name}')
        # TeXShop's turn left out: the source written for no turn, checked against the turns shown.
        counter += 1
        job = temp / f'job{counter}'
        job.mkdir()
        shutil.copy(source, job / 'source.pdf')
        run([str(probe), 'make', str(job / 'source.pdf'), 'lr', '0', '0', 'crop', '', 'all', str(job / 'input.pdf'), str(job / 'job.tex'), str(job / 'layout.json')], job)
        pdftex(job, 'job.tex')
        v = run([str(probe), 'verify', str(job / 'source.pdf'), str(job / 'job.pdf'), str(job / 'layout.json'), 'crop', turn_sets[1], 'lr', '0', '0', 'all'], job)
        if v.returncode == 0:
            failures += 1
            print("FAIL: mutation not detected: TeXShop's turn left out")
        else:
            print("mutation detected: TeXShop's turn left out")
        # The icons: the numbers of the spread the Preview shows, with and without a cover, either direction.
        icons = run([str(probe), 'icons', str(source)], temp)
        print(icons.stdout.strip())
        if icons.returncode:
            failures += 1
            print('FAIL: the icons differ from the spread the Preview shows')
        mutated = temp / 'mutated-ui'
        mutated.mkdir()
        ui = (PREVIEW / 'TSSpreadCombineUI.m').read_text()
        for name, old, new in [('the icons without the cover', 'NSArray<NSString *> *pair = cover ? @[@"2", @"3"] : @[@"1", @"2"];', 'NSArray<NSString *> *pair = @[@"1", @"2"];'),
                               ('the drawing ignoring the numbers', 'NSString *number = numbersShown[i];', 'NSString *number = numbersShown.count && i == 0 ? @"1" : @"2";'),
                               ('the item not drawn again for the cover', '(cover ? 2 : 0)', '(cover ? 0 : 0)')]:
            if old not in ui:
                failures += 1
                print(f'FAIL: mutation did not apply: {name}')
                continue
            (mutated / 'TSSpreadCombineUI.m').write_text(ui.replace(old, new, 1))
            m = temp / 'probe-mutated'
            b = run(['clang', '-fobjc-arc', '-Wall', '-Werror', '-I', str(PREVIEW), str(ROOT / 'Tests/SpreadCombineProbe.m'),
                     str(PREVIEW / 'TSSpreadCombine.m'), str(mutated / 'TSSpreadCombineUI.m'), '-framework', 'Cocoa', '-framework', 'Quartz', '-o', str(m)], temp)
            r = run([str(m), 'icons', str(source)], temp)
            if b.returncode or r.returncode == 0 or 'FAIL' not in r.stdout:
                failures += 1
                print(f'FAIL: mutation not detected: {name}')
            else:
                print(f'mutation detected: {name}')
    print('PASS: Combine Spreads combines the pages exactly as they are seen' if not failures else f'FAIL: {failures} problems')
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
