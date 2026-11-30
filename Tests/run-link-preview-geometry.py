#!/usr/bin/env python3
"""Exercise link-preview geometry and PDF drawing without launching TeXShop."""
from pathlib import Path
import argparse
import subprocess
import tempfile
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
    # The popup below the pointer starts right below it, under the tool tip (#17).
    'tooltip-gap-ignored': ('    CGFloat positiveGap = flipped ? belowGap : TSLinkPreviewCursorGap;\n    CGFloat negativeGap = flipped ? TSLinkPreviewCursorGap : belowGap;\n',
                            '    CGFloat positiveGap = TSLinkPreviewCursorGap;\n    CGFloat negativeGap = TSLinkPreviewCursorGap;\n'),
    # The tool tip's room is left on the wrong side.
    'tooltip-gap-wrong-side': ('    CGFloat positiveGap = flipped ? belowGap : TSLinkPreviewCursorGap;\n    CGFloat negativeGap = flipped ? TSLinkPreviewCursorGap : belowGap;\n',
                               '    CGFloat positiveGap = flipped ? TSLinkPreviewCursorGap : belowGap;\n    CGFloat negativeGap = flipped ? belowGap : TSLinkPreviewCursorGap;\n'),
    # A popup moved to the other side for lack of room keeps the gap of its first side.
    'tooltip-gap-alternative': ('            CGFloat alternative = positiveY ? cursor.y - height - negativeGap : cursor.y + positiveGap;',
                                '            CGFloat alternative = positiveY ? cursor.y - height - positiveGap : cursor.y + negativeGap;'),
    # The room follows the cursor alone, so the open hand of the scroll tool gets less than the tool tip takes.
    'tooltip-room-follows-cursor': ('    CGFloat belowHotSpot = MAX(TSLinkPreviewCursorDepth(cursor), TSLinkPreviewCursorDepth(NSCursor.pointingHandCursor));\n',
                                    '    CGFloat belowHotSpot = TSLinkPreviewCursorDepth(cursor);\n'),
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
        assert header.count(old) == 1, args.mutation
        (Path(directory) / "TSLinkPreviewGeometry.h").write_text(header.replace(old, new))
        includes = ['-I', directory, *includes]
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework", "PDFKit",
        *includes, str(root / "Tests/LinkPreviewGeometry.m"),
        "-o", str(executable),
    ], check=True)
    result = subprocess.run([str(executable), str(root / "DocumentSources/Manual Source/Manual.pdf")],
                            capture_output=True, text=True)
    print(result.stdout, end='')
    if args.mutation:
        assert result.returncode != 0, 'mutation %s was not detected' % args.mutation
        print('PASS: detected mutation %s (%s)' % (args.mutation, result.stderr.strip()))
    else:
        print(result.stderr, end='')
        result.check_returncode()
