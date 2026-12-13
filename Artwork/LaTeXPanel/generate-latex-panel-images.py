#!/usr/bin/env python3
"""Write the images of the Math, Symbols and Greek buttons of the LaTeX Panel into Resources/Images.xcassets.

latex-panel-images.tex is typeset with LuaLaTeX twice, for the light and the dark
appearance. Each page becomes one PDF in the image set of its button (m1-m55 for Math,
s1-s55 for Symbols, g1-g41 for Greek, numbered as the entries of completion.plist from 1),
then one for each other shape of a symbol (VARIANTS), with the letters turned into outlines by Ghostscript, so no font is embedded. The image sets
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

# The other shapes of some symbols, after the groups: the name of the image set of each, in the order of the
# last pages of latex-panel-images.tex. The name is the button's own (m7 for \emptyset) with "v" and the
# number of the shape, the button's own being 1 (TSLaTeXPanelVariantDefinitions in TSLaTeXPanelController.m).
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

if __name__ == "__main__":
    with open(os.path.join(ROOT, "Resources", "TeXShop", "LatexPanel", "completion.plist"), "rb") as file:
        completion = plistlib.load(file)
    names = [f"{prefix}{n}" for group, prefix in GROUPS for n in range(1, len(completion[group]) + 1)] + VARIANTS
    write_image_sets(os.path.join(HERE, "latex-panel-images.tex"), names, 30, 37)
