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
import shutil
import subprocess
import sys
import tempfile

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


def main():
    for tool in ("lualatex", "gs"):
        if shutil.which(tool) is None:
            sys.exit(f"{tool} is not on PATH")
    with tempfile.TemporaryDirectory() as work:
        shutil.copy(os.path.join(HERE, "typeset-icons.tex"), work)
        for mode in ("light", "dark"):
            run("lualatex", "-interaction=nonstopmode", "-halt-on-error", f"-jobname={mode}",
                f"\\def\\mode{{{mode}}}\\input{{typeset-icons.tex}}", cwd=work)
            for page, name in enumerate(NAMES, start=1):
                folder = os.path.join(ASSETS, f"{name}.imageset")
                filename = f"{name}.pdf" if mode == "light" else f"{name}-dark.pdf"
                run("gs", "-q", "-dSAFER", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                    "-dNoOutputFonts", "-dCompatibilityLevel=1.4",
                    # No dates, document ID or XMP, so that the same source gives the same files.
                    "-dOmitInfoDate", "-dOmitID", "-dOmitXMP",
                    f"-dFirstPage={page}", f"-dLastPage={page}",
                    f"-sOutputFile={os.path.join(folder, filename)}", os.path.join(work, f"{mode}.pdf"))
    for name in NAMES:
        folder = os.path.join(ASSETS, f"{name}.imageset")
        keep = {f"{name}.pdf", f"{name}-dark.pdf", "Contents.json"}
        for entry in os.listdir(folder):
            if entry not in keep:
                os.remove(os.path.join(folder, entry))
        with open(os.path.join(folder, "Contents.json"), "w") as file:
            json.dump(contents(name), file, indent=2)
            file.write("\n")
    print(f"Wrote {len(NAMES)} image sets in {ASSETS}")


if __name__ == "__main__":
    main()
