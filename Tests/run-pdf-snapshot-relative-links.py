#!/usr/bin/env python3
"""Relative file links of a PDF read from its private clone open next to the PDF, without app preferences."""
from pathlib import Path
import re,subprocess,tempfile
from source_tree import include_args, source_file
root=Path(__file__).resolve().parents[1]

def link_pdf(links):
    """A one-page PDF with one link per (text, action) pair; the text is the annotation's /Contents."""
    objects=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>',None]
    refs=[]
    for i,(name,action) in enumerate(links):
        y=700-40*i
        objects.append(f'<< /Type /Annot /Subtype /Link /Rect [72 {y} 300 {y+20}] /Border [0 0 0] /Contents ({name}) /A {action} >>')
        refs.append(f'{len(objects)} 0 R')
    objects[2]=f'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [{" ".join(refs)}] >>'
    out=b'%PDF-1.4\n';offsets=[]
    for n,body in enumerate(objects,1):
        offsets.append(len(out));out+=f'{n} 0 obj\n{body}\nendobj\n'.encode()
    xref=len(out)
    out+=f'xref\n0 {len(objects)+1}\n0000000000 65535 f \n'.encode()
    out+=b''.join(f'{o:010d} 00000 n \n'.encode() for o in offsets)
    out+=f'trailer\n<< /Size {len(objects)+1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode()
    return out

view=source_file(root,'MyPDFKitView.m').read_text(encoding='utf-8')
body=re.search(r'- \(void\)PDFViewWillClickOnLink:\(PDFView \*\)sender withURL:\(NSURL \*\)url\n\{(.*?)\n\}',view,re.S)
if not body or 'TSExternalPDFLinkURL(self.document, url)' not in body.group(1) or 'super PDFViewWillClickOnLink' not in body.group(1):
    raise SystemExit('FAIL: MyPDFKitView passes link clicks to PDFView with TSExternalPDFLinkURL')
print('PASS: MyPDFKitView moves link URLs out of the clone')

with tempfile.TemporaryDirectory(prefix='texshop-pdf-relative-links-') as td:
    t=Path(td);folder=t/'papers';folder.mkdir()
    pdf=folder/'test.pdf'
    pdf.write_bytes(link_pdf([
        ('same','<< /S /Launch /F (./target.pdf) >>'),
        ('bare','<< /S /Launch /F (target.pdf) >>'),
        ('space','<< /S /Launch /F (sub dir/a b.pdf) >>'),
        ('up','<< /S /Launch /F (../other.pdf) >>'),
        ('missing','<< /S /Launch /F (./missing.pdf) >>'),
        ('web','<< /S /URI /URI (https://texshop.app/) >>'),
    ]))
    (folder/'target.pdf').write_bytes(b'%PDF-1.4\n')
    (folder/'sub dir').mkdir();(folder/'sub dir'/'a b.pdf').write_bytes(b'%PDF-1.4\n')
    (t/'other.pdf').write_bytes(b'%PDF-1.4\n')
    subprocess.run(['xcrun','clang','-fobjc-arc','-framework','Cocoa','-framework','PDFKit',*include_args(root),
        str(root/'Tests/PDFSnapshotRelativeLinks.m'),str(root/'Sources/Preview/TSExternalPDFSnapshot.m'),'-o',str(t/'probe')],check=True)
    subprocess.run([str(t/'probe'),str(pdf)],check=True)
