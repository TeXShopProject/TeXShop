#!/usr/bin/env python3
"""Write the images of the typeset toolbar buttons into Resources/Images.xcassets.

typeset-icons.tex is typeset with LuaLaTeX twice, for the light and the dark
appearance. Each page becomes one PDF in the image set of its button, with the
letters turned into outlines by Ghostscript, so no font is embedded. The image
sets keep the vectors, so the buttons are sharp at every scale.

Run from the repository root:  python3 Artwork/ToolbarIcons/generate-toolbar-icons.py
It needs lualatex (TeX Live, with TeX Gyre Heros and mflogo) and gs on PATH.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from vector_images import write_image_sets  # noqa: E402

# The image sets in the order of the pages of typeset-icons.tex.
NAMES = ["TeXAction", "LaTeXAction", "BibTeXAction", "MakeIndexAction", "MetaPostAction", "MetaFontAction"]

if __name__ == "__main__":
    write_image_sets(os.path.join(HERE, "typeset-icons.tex"), NAMES, 32, 32)
