#!/usr/bin/env python3
"""Check that open entries of the Preview drawer's outline stay open after the PDF is read again."""
from pathlib import Path
import argparse
import os
import re
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from source_tree import include_args, source_file

MUTATIONS = {
    'no-reopen': ('    [outlineView reloadData];\n    [self expandRememberedChildrenOf:nil];\n',
                  '    [outlineView reloadData];\n'),
    'title-only': ('                occurrence++;\n', '                ;\n'),
    'no-scroll': ('        [clipView scrollToPoint:bounds.origin];\n', ''),
    'forget-inner': ('    // as NSOutlineView does for items it already knows.\n    [self expandRememberedChildrenOf:item];\n',
                     '    // as NSOutlineView does for items it already knows.\n'),
    'keep-closed': ('    [_expandedKeys removeObject:', '    [_expandedKeys member:'),
    'forget-on-parent-close': ('    if (parent != nil && ![_outlineView isItemExpanded:parent] && !closingAll)\n        return;\n', ''),
    # #71: the drawer's state after the next launch.
    'state-keys-lost': ('        [_expandedKeys removeAllObjects];\n', '        return;\n'),
    'state-scroll-lost': ('        origin.y = scrollY.doubleValue;\n', '        ;\n'),
    'state-divider-lost': ('        [split setPosition:round(whole * share.doubleValue) ofDividerAtIndex:0];\n', ''),
    'state-divider-not-kept': ('            state[@"share"] = @(one / (one + two));\n', '            ;\n'),
    'state-keys-not-kept': ('    state[@"expanded"] = [[_expandedKeys allObjects] sortedArrayUsingSelector:@selector(compare:)];\n', ''),
    'option-ignored': ('&& !closingAll)', ')'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

# MyPDFKitView must rebuild the drawer's outline through TSOutlineExpansion.
view = source_file(root, 'MyPDFKitView.m').read_bytes().decode('latin-1')
setup = re.search(r'- \(void\) setupOutline\n\{(.*?)\n\}\n', view, re.S).group(1)
assert '[_outlineView reloadData]' not in setup, 'setupOutline reloads the outline view directly'
assert setup.count('[self.outlineExpansion reloadOutline]') == 2, 'setupOutline does not use TSOutlineExpansion'
assert 'initWithOutlineView: _outlineView' in setup, 'setupOutline does not create TSOutlineExpansion'

with tempfile.TemporaryDirectory(prefix='texshop-outline-expansion-') as directory:
    implementation = source_file(root, 'TSOutlineExpansion.m')
    if args.mutation:
        text = implementation.read_text()
        old, new = MUTATIONS[args.mutation]
        text = replace_counted(text, old, new, args.mutation)
        implementation = Path(directory) / 'TSOutlineExpansion.m'
        implementation.write_text(text)
    executable = Path(directory) / 'probe'
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'Quartz',
                            '-I', str(root / 'Tests'), *include_args(root), str(implementation), str(root / 'Tests/OutlineExpansion.m'),
                            '-o', str(executable)], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = Path(directory) / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
    result = subprocess.run([str(executable), str(root / 'DocumentSources/Manual Source/Manual.pdf')],
                            capture_output=True, text=True, env=env, timeout=120)
    print(result.stdout, end='')
    print(result.stderr, end='', file=sys.stderr)
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit(1)
