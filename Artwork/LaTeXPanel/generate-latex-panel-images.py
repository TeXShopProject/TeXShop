#!/usr/bin/env python3
"""Write the images of the Math, Symbols and Greek buttons of the LaTeX Panel into Resources/Images.xcassets.

latex-panel-images.tex is typeset with LuaLaTeX twice, for the light and the dark
appearance. Each page becomes one PDF in the image set of its button (m1-m55 for Math,
s11-s55 for Symbols, g1-g41 for Greek, numbered as the entries of completion.plist from 1; the
first ten Symbols entries are no longer buttons), then one for each other shape of a symbol
(VARIANTS) and one for each shape of the bracket keys (PAIRS), with the letters turned into
outlines by Ghostscript, so no font is embedded. The image sets
keep the vectors, so the buttons are sharp at every scale.

Run from the repository root:  python3 Artwork/LaTeXPanel/generate-latex-panel-images.py
It needs lualatex (TeX Live) and gs on PATH.
"""
import os
import plistlib
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from vector_images import ROOT, write_image_sets  # noqa: E402

# The pages of latex-panel-images.tex: the groups of completion.plist in this order.
GROUPS = [("Math", "m"), ("Symbols", "s"), ("Greek", "g")]

# The entries of completion.plist each group's pictures begin with: the first ten of Symbols (the braces, brackets
# and bars of the former first row) gave way to the bracket keys (PAIRS).
FIRST = {"Math": 1, "Symbols": 11, "Greek": 1}

# The other shapes of some symbols, after the groups: the name of the image set of each, in the order of the
# last pages of latex-panel-images.tex. The name is the button's own (m7 for \emptyset) with "v" and the
# number of the shape, the button's own being 1 (the shapes of Resources/LaTeXPanel/DefaultButtons.plist).
VARIANTS = [
    "m7v2",  # \varnothing
    "s45v2", "s45v3",  # \leq, \leqq
    "s46v2", "s46v3",  # \geq, \geqq
    "s55v2", "s55v3",  # \nleq, \nleqq
    "s44v2", "s44v3",  # \ngeq, \ngeqq
    "m1v2",  # \hslash
    "m11v2",  # \vartriangle
    "s11v2",  # \ldots
    "s14v2",  # \subseteqq
    "s15v2",  # \supseteqq
    "s23v2",  # \varpropto
    "g12v2",  # \varkappa
    "g31v2",  # \varGamma
    "g32v2",  # \varDelta
    "g33v2",  # \varTheta
    "g34v2",  # \varLambda
    "g35v2",  # \varXi
    "g36v2",  # \varPi
    "g37v2",  # \varSigma
    "g38v2",  # \varUpsilon
    "g39v2",  # \varPhi
    "g40v2",  # \varPsi
    "g41v2",  # \varOmega
]

# The bracket keys of the first row of the Symbols page, tags 0-7 (Symbols.55 to Symbols.62 in
# Resources/LaTeXPanel/DefaultButtons.plist): s56 to s63, each the brackets as they are, then v2 to v6 for
# \big, \Big, \bigg, \Bigg and \left ... \right, the order of their shapes.
PAIRS = [f"s{n}" + suffix for n in range(56, 64) for suffix in ("", "v2", "v3", "v4", "v5", "v6")]

if __name__ == "__main__":
    # The completion.plist TeXShop came with up to 6.00, which numbers the pictures.
    with open(os.path.join(ROOT, "Tests", "Fixtures", "LaTeXPanelBundledCompletion.plist"), "rb") as file:
        completion = plistlib.load(file)
    names = [f"{prefix}{n}" for group, prefix in GROUPS for n in range(FIRST[group], len(completion[group]) + 1)]
    names += VARIANTS + PAIRS
    write_image_sets(os.path.join(HERE, "latex-panel-images.tex"), names, 30, 37)
