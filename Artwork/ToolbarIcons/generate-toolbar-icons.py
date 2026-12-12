#!/usr/bin/env python3
"""Write the images of the typeset toolbar buttons into Resources/Images.xcassets.

typeset-icons.tex is typeset with LuaLaTeX twice, for the light and the dark
appearance. Each page becomes one PDF in the image set of its button, with the
letters turned into outlines by Ghostscript, so no font is embedded. The image
sets keep the vectors, so the buttons are sharp at every scale.

Run from the repository root:  python3 Artwork/ToolbarIcons/generate-toolbar-icons.py
It needs lualatex (TeX Live, with TeX Gyre Heros and mflogo) and gs on PATH.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASSETS = os.path.join(ROOT, "Resources", "Images.xcassets")
# The image sets in the order of the pages of typeset-icons.tex.
NAMES = ["TeXAction", "LaTeXAction", "BibTeXAction", "MakeIndexAction", "MetaPostAction", "MetaFontAction"]


def run(*args, cwd=None):
    result = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"{args[0]} failed:\n{result.stdout[-2000:]}\n{result.stderr[-2000:]}")


def contents(name):
    return {
        "images": [
            {"filename": f"{name}.pdf", "idiom": "universal"},
            {"appearances": [{"appearance": "luminosity", "value": "dark"}],
             "filename": f"{name}-dark.pdf", "idiom": "universal"},
        ],
        "info": {"author": "xcode", "version": 1},
        "properties": {"preserves-vector-representation": True},
    }


def check(path):
    """Stop unless the PDF is one 32 x 32 pt page with something drawn on it."""
    with open(path, "rb") as file:
        data = file.read()
    boxes = re.findall(rb"/MediaBox\s*\[([^\]]*)\]", data)
    if len(boxes) != 1 or boxes[0].split() != [b"0", b"0", b"32", b"32"]:
        sys.exit(f"{os.path.basename(path)} is not one page of 32 x 32 pt")
    # The letters are filled outlines: look for a fill in the content of the page. (Ghostscript's
    # bbox device cannot tell, since it does not count white, the ink of the dark images.)
    drawn = False
    for stream in re.findall(rb"stream\r?\n(.*?)endstream", data, re.S):
        try:
            content = zlib.decompressobj().decompress(stream)
        except zlib.error:
            content = stream
        if re.search(rb"(^|\s)(f\*?|B\*?|b\*?)(\s|$)", content):
            drawn = True
    if not drawn:
        sys.exit(f"{os.path.basename(path)} has nothing drawn on it")


def main():
    for tool in ("lualatex", "gs"):
        if shutil.which(tool) is None:
            sys.exit(f"{tool} is not on PATH")
    with tempfile.TemporaryDirectory() as work:
        shutil.copy(os.path.join(HERE, "typeset-icons.tex"), work)
        made = {}
        for mode in ("light", "dark"):
            run("lualatex", "-interaction=nonstopmode", "-halt-on-error", f"-jobname={mode}",
                f"\\def\\mode{{{mode}}}\\input{{typeset-icons.tex}}", cwd=work)
            with open(os.path.join(work, f"{mode}.log"), encoding="utf-8", errors="replace") as log:
                pages = re.search(r"Output written on .*?\((\d+) pages?", log.read(), re.S)
            if pages is None or int(pages.group(1)) != len(NAMES):
                sys.exit(f"typeset-icons.tex must give {len(NAMES)} pages, one for each of {', '.join(NAMES)}")
            for page, name in enumerate(NAMES, start=1):
                filename = f"{name}.pdf" if mode == "light" else f"{name}-dark.pdf"
                output = os.path.join(work, filename)
                run("gs", "-q", "-dSAFER", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                    "-dNoOutputFonts", "-dCompatibilityLevel=1.4",
                    # No dates, document ID or XMP, so that the same source gives the same files.
                    "-dOmitInfoDate", "-dOmitID", "-dOmitXMP",
                    f"-dFirstPage={page}", f"-dLastPage={page}",
                    f"-sOutputFile={output}", os.path.join(work, f"{mode}.pdf"))
                check(output)
                made[os.path.join(ASSETS, f"{name}.imageset", filename)] = output
        # Every image is made and checked: only now are the image sets changed.
        for target, output in made.items():
            shutil.copyfile(output, target)
    for name in NAMES:
        folder = os.path.join(ASSETS, f"{name}.imageset")
        # The PNG these sets held before; no other file is removed.
        old = os.path.join(folder, f"{name}.png")
        if os.path.exists(old):
            os.remove(old)
        with open(os.path.join(folder, "Contents.json"), "w") as file:
            json.dump(contents(name), file, indent=2)
            file.write("\n")
    print(f"Wrote {len(NAMES)} image sets in {ASSETS}")


if __name__ == "__main__":
    main()
