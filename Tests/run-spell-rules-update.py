#!/usr/bin/env python3
"""Every rules file that an earlier version put in place is replaced by the current one when it is
unedited, and kept when it is edited (#104: new language names reach people who never edited it)."""
import subprocess, tempfile
from pathlib import Path
from source_tree import include_args
root = Path(__file__).resolve().parents[1]
rules = 'Resources/TeXShop/SpellCheck/SpellingExclusions.txt'
current = (root / rules).read_bytes()
import hashlib, re
# Every version in the history: through renames (--follow) and through merges (--full-history,
# which also lists a version first made when a merge conflict was resolved).
versions = []
for options in (['--follow'], ['--full-history', '-m']):
    log = subprocess.check_output(['git', 'log', *options, '--name-only', '--format=%H', 'HEAD', '--', rules],
                                  cwd=root, text=True).split()
    versions += list(zip(log[0::2], log[1::2]))
earlier = {}
for commit, path in versions:
    data = subprocess.run(['git', 'show', f'{commit}:{path}'], cwd=root, capture_output=True).stdout
    if data and data != current:
        earlier.setdefault(data, commit[:9])
assert earlier, 'no earlier rules files in the history'
# The list in the source has every earlier version. A tree that takes the changes of another in one
# piece has fewer versions in its history than are listed; the others do no harm.
source = (root / 'Sources/Editor/TSSpellExclusions.m').read_text()
body = source[source.index('TSEarlierBundledRules(void)'):]
listed = set(re.findall(r'@"([0-9a-f]{64})"', body[:body.index(']];')]))
history = {hashlib.sha256(data).hexdigest() for data in earlier}
if history - listed:
    raise SystemExit('FAIL: earlier rules files of the history are not listed in TSSpellExclusions.m: '
                     f'{sorted(history - listed)}')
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
    home = t / 'home'
    home.mkdir()
    env = dict(__import__('os').environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
    subprocess.run([str(t / 'probe'), str(root / rules), str(t / 'work'), *files], check=True, timeout=60, env=env)
