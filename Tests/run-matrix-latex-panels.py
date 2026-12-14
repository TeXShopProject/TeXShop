#!/usr/bin/env python3
"""The Matrix and LaTeX panels in every language, loaded offscreen with their own controllers and the
application's factory defaults (MatrixLaTeXPanels.m): what their buttons insert is unchanged, the Matrix
panel numbers its rows without a ruler, starts them below the header and makes Insert the default button,
and the LaTeX panel shows its groups with segmented controls, draws its buttons from LaTeXPanelButtons
and draws its symbols in the color of text.
Their layout in every language is checked by run-interface-label-fit.py."""
from pathlib import Path
import subprocess, sys, tempfile
from source_tree import include_args
from panel_sources import DEFINE, panel_controller_sources, panel_environment
root = Path(__file__).resolve().parents[1]
interfaces = root / 'Resources/Interfaces'


def loaded(folder):
    # The application loads keyedobjects-101300.nib where it exists.
    newer = folder / 'keyedobjects-101300.nib'
    return newer if newer.exists() else folder / 'keyedobjects.nib'


entries = [f'{lproj.stem}|{loaded(lproj / "matrixpanel.nib")}|{loaded(lproj / "completionpanel1.2.nib")}'
           for lproj in sorted(interfaces.glob('*.lproj')) if (lproj / 'matrixpanel.nib').exists()]
assert len(entries) == 12, entries
with tempfile.TemporaryDirectory(prefix='texshop-panels-') as tmp:
    tmp = Path(tmp)
    binary = tmp / 'MatrixLaTeXPanels'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', DEFINE, '-I', str(root / 'Tests'), *include_args(root),
                    str(root / 'Tests/MatrixLaTeXPanels.m'), *panel_controller_sources(root), '-o', str(binary)], check=True)
    # One language to a process, one after another: all of them in one process grew to many gigabytes.
    failed = []
    for entry in entries:
        language = entry.split('|')[0]
        result = subprocess.run([str(binary), entry], capture_output=True, text=True, timeout=600, env=dict(panel_environment(root, tmp / 'home'), TS_BUNDLED_COMPLETION=str(root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'), TMPDIR=str(tmp) + '/'))
        if result.returncode:
            failed.append(language)
            problems = [line for line in result.stdout.splitlines() if line.startswith('FAIL')]
            print(f'FAIL in {language} (exit {result.returncode}):')
            for line in problems or ['(no check failed; the end of what it wrote follows)']:
                print('  ' + line)
            if not problems:
                print(result.stderr[-3000:], file=sys.stderr)
    if failed:
        print('FAIL: ' + ', '.join(failed))
        sys.exit(1)
    print(f'PASS: in {len(entries)} languages, one process each, the Matrix panel inserts what it did, numbers its rows without a ruler, '
          'starts its rows below the header, makes Insert the default button and its table works like a spreadsheet, and the LaTeX panel '
          'shows its groups with segmented controls, posts what it did, names its custom buttons, draws its buttons from LaTeXPanelButtons '
          'as it changes with 30 custom buttons in 5 rows, shows on each environment, typeface and bundled custom button the environment or '
          'command it inserts and shows the Math, Symbols and Greek buttons as pictures of what they insert, in the color of text')
