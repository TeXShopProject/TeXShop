#!/usr/bin/env python3
"""Every rules file that an earlier version put in place is replaced by the current one when it is
unedited, and kept when it is edited (#104: new language names reach people who never edited it)."""
import subprocess, tempfile
from pathlib import Path
from source_tree import include_args
root = Path(__file__).resolve().parents[1]
rules = 'Resources/TeXShop/SpellCheck/SpellingExclusions.txt'
current = (root / rules).read_bytes()
log = subprocess.check_output(['git', 'log', '--follow', '--name-only', '--format=%H', 'HEAD', '--', rules],
                              cwd=root, text=True).split()
earlier = {}
for commit, path in zip(log[0::2], log[1::2]):
    data = subprocess.check_output(['git', 'show', f'{commit}:{path}'], cwd=root)
    if data != current:
        earlier.setdefault(data, commit[:9])
assert earlier, 'no earlier rules files in the history'
with tempfile.TemporaryDirectory(prefix='texshop-spell-rules-update-') as td:
    t = Path(td)
    files = []
    for n, (data, commit) in enumerate(earlier.items()):
        f = t / f'{n:02d}-{commit}.txt'
        f.write_bytes(data)
        files.append(str(f))
    (t / 'work').mkdir()
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-DTSSPELL_STANDALONE_TEST', *include_args(root),
                    '-framework', 'Foundation', str(root / 'Tests/SpellCheck/rules-update.m'),
                    str(root / 'Sources/Editor/TSSpellExclusions.m'), str(root / 'Sources/App/TSLibraryRepair.m'),
                    '-o', str(t / 'probe')], check=True)
    subprocess.run([str(t / 'probe'), str(root / rules), str(t / 'work'), *files], check=True, timeout=60)
