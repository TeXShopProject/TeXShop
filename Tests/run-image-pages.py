#!/usr/bin/env python3
"""A TIFF of several pages is shown, turned and printed as the pages of a PDF in the window of an image file."""
from pathlib import Path
import argparse, subprocess, tempfile
from source_tree import include_args

p = argparse.ArgumentParser(); p.add_argument('--mutations', action='store_true'); args = p.parse_args()
r = Path(__file__).resolve().parents[1]
helper = r / 'Sources/Preview/TSImagePages.m'
document = (r / 'Sources/Document/TSDocument.m').read_text(encoding='utf-8', errors='replace')

# The window of a TIFF uses the PDF way of its view when the TIFF has several pages: pages, page buttons, Display Format.
tiff = document[document.index('([fileExtension isEqualToString: @"tif"])) {'):]
tiff = tiff[:tiff.index('} else if')]
assert 'TSImagePagesPDFData([NSURL fileURLWithPath: imagePath])' in tiff
assert '[NSPDFImageRep imageRepWithData: pages]' in tiff and '[previousButton setEnabled:pages != nil];' in tiff
assert "[pdfView setImageType: [self.texRep isKindOfClass: [NSPDFImageRep class]] ? isPDF : self.documentType];" in document
# Print prints every page.
assert 'aRep = self.texRep; // the pages of a TIFF of several pages' in document
assert '[[PDFDocument alloc] initWithData: [(NSPDFImageRep *)aRep PDFRepresentation]]' in document
# A JPEG or PNG is still a picture of one page.
assert document.count('TSImagePagesPDFData(') == 1

with tempfile.TemporaryDirectory(prefix='texshop-image-pages-') as directory:
    d = Path(directory)
    command = ['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror', '-mmacosx-version-min=14.6', *include_args(r),
               '-framework', 'Foundation', '-framework', 'ImageIO', '-framework', 'CoreGraphics',
               str(r / 'Tests/ImagePages.m'), str(helper), '-o', str(d / 'probe')]

    def run(source=None):
        subprocess.run([str(source) if x == str(helper) and source else x for x in command], check=True)
        return subprocess.run([str(d / 'probe'), str(d)], capture_output=True, text=True, timeout=60)

    result = run(); print(result.stdout.strip(), result.stderr.strip()); assert result.returncode == 0
    if args.mutations:
        text = helper.read_text()
        for name, old, new, failure in [
            ('last-page-dropped', 'i < count; i++', 'i + 1 < count; i++', 'One PDF page for each page of the TIFF'),
            ('ignore-resolution', 'CGImageGetWidth(image) * 72.0 / TSImagePagesResolution(properties, kCGImagePropertyDPIWidth)', 'CGImageGetWidth(image)', 'A page has the size of its image at its resolution'),
            ('first-image-only', 'CGImageSourceCreateImageAtIndex(source, i, NULL)', 'CGImageSourceCreateImageAtIndex(source, 0, NULL)', 'The pages are in the order of the TIFF and show its images'),
        ]:
            assert text.count(old) == 1, name
            changed = d / 'TSImagePages.m'; changed.write_text(text.replace(old, new)); result = run(changed)
            assert result.returncode and 'FAIL: ' + failure in result.stderr, (name, result.stderr)
            print('DETECTED', name)
        assert run().returncode == 0; print('NORMAL CONTROL')
print('image pages: OK')
