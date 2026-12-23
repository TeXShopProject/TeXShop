#!/usr/bin/env python3
"""The keys of the console input's placeholder are drawn smaller, so the top of ↩⃣ is not cut off (no window is shown)."""
from pathlib import Path
import html
import re
import subprocess
import sys
import tempfile
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
lines = []
for nib in sorted((root / 'Resources/Interfaces').glob('*.lproj/TSDocument.nib/designable.nib')):
    text = nib.read_text(encoding='utf-8')
    m = re.search(r'<textField[^>]*>\s*<rect key="frame" x="[\d.]+" y="[\d.]+" width="([\d.]+)" height="36"/>(?:(?!</textField>).)*?placeholderString="([^"]*\u20e3[^"]*)"', text, re.S)
    assert m, nib
    lines.append(f'{nib.parts[-3]}\t{m[1]}\t{html.unescape(m[2])}\t{nib.with_name("keyedobjects.nib")}')
assert len(lines) == 12, len(lines)
with tempfile.TemporaryDirectory(prefix='texshop-console-keycap-') as tmp:
    listing = Path(tmp) / 'placeholders.txt'
    listing.write_text('\n'.join(lines) + '\n', encoding='utf-8')
    exe = Path(tmp) / 'console-keycap'
    subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'PDFKit', '-framework', 'WebKit',
                    '-framework', 'Quartz', '-I', str(root / 'Tests'), *include_args(root),
                    str(root / 'Tests/ConsoleKeycapPlaceholder.m'), '-o', str(exe)], check=True)
    result = subprocess.run([str(exe), str(listing)], capture_output=True, text=True, timeout=300)
    print(result.stdout, end='')
    if result.returncode:
        sys.exit(result.stderr or 'FAIL')
