#!/usr/bin/env python3
"""Exercise link-preview geometry and PDF drawing without launching TeXShop."""
from pathlib import Path
import argparse
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from source_tree import include_args

MUTATIONS = {
    'move-unclamped': ('    up.origin = NSMakePoint(x, y);\n', '    up.origin = NSMakePoint(NSMinX(up) + delta.width, NSMinY(up) + (flipped ? -delta.height : delta.height));\n'),
    'move-confined': ('    CGFloat keptWidth = MIN(MAX(kept.width, 0), NSWidth(up)), keptHeight = MIN(MAX(kept.height, 0), NSHeight(up));\n',
                      '    CGFloat keptWidth = NSWidth(up), keptHeight = NSHeight(up);\n'),
    'resize-anchor': ('        source.origin.x += change / sx; source.size.width -= change / sx;\n', '        source.size.width -= change / sx;\n'),
    'resize-minimum': ('NSMaxX(up) - minimum.width);', 'NSMaxX(up));'),
    'pan-unclamped': ('    source.origin.x = TSLinkPreviewClamp(NSMinX(source) - contentDelta.width, 0,\n                                         MAX(0, pageSize.width - NSWidth(source)));\n',
                      '    source.origin.x = NSMinX(source) - contentDelta.width;\n'),
    'edge-orientation': ('    if (flipped) point.y = -point.y;\n    grip', '    grip'),
    'kept-side-moves': ('    if (!keepSide) {\n        if (y < NSMinY(available)', '    {\n        if (y < NSMinY(available)'),
    'bottom-fills-up': ('    CGFloat y = MAX(top - height, 0);\n    height = top - y;\n',
                        '    CGFloat y = TSLinkPreviewClamp(top - height, 0, pageSize.height - height);\n'),
    'kept-side-shrinks': ('    if (!keepSide) scale = MIN(scale, available.size.height / height);\n',
                          '    scale = MIN(scale, available.size.height / height);\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="texshop-link-preview-") as directory:
    executable = Path(directory) / "probe"
    includes = include_args(root)
    if args.mutation:
        header = (root / "Sources/Preview/TSLinkPreviewGeometry.h").read_text()
        old, new = MUTATIONS[args.mutation]
        (Path(directory) / "TSLinkPreviewGeometry.h").write_text(replace_counted(header, old, new, args.mutation))
        includes = ['-I', directory, *includes]
    built = subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework", "PDFKit",
        *includes, str(root / "Tests/LinkPreviewGeometry.m"),
        "-o", str(executable),
    ], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    result = subprocess.run([str(executable), str(root / "DocumentSources/Manual Source/Manual.pdf")],
                            capture_output=True, text=True)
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
