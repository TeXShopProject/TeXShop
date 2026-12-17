#!/usr/bin/env python3
"""Write the images of the buttons of the LaTeX Panel's symbol pages into Resources/Images.xcassets.

Which images there are comes from the layout file, the JSON the panel's catalog is made from: every
shape of every button has an Image whose Kind tells how it is drawn (existing, redraw, new, shared;
none for a shape shown by its title) and whose Stem names its image set. Every stem of a shape that is
not shown by its title gets one image set, in the order the layout file first names it. By default only
the images the layout file draws anew (Kind new or redraw) are written; --all writes the existing and
shared ones too, and --stems s56,s57 only the ones it lists. The existing ones come out looking the same, but their bytes change, since Ghostscript writes the page
number it took each from into the file.

latex-panel-images.tex holds the drawing of each stem (\\img{stem}{drawing}). It is typeset with LuaLaTeX
twice, for the light and the dark appearance, with the stems as \\stems, one page for each; each page
becomes one PDF in the image set of its stem, with the letters turned into outlines by Ghostscript, so
no font is embedded. The image sets keep the vectors, so the buttons are sharp at every scale. A stem
the layout file names but latex-panel-images.tex does not draw stops the run before any image set is
changed. No image set is removed: one the layout file no longer names is listed at the end. Then
fit-latex-panel-images.py makes every picture as large as its button allows.

Run from the repository root:
    python3 Artwork/LaTeXPanel/generate-latex-panel-images.py [--all] [--layout path/to/layout.json]
The layout file is the one --layout names, else the one the environment variable LATEX_PANEL_LAYOUT
names, else LAYOUT_NAME in the TeXShop-audit folder next to the repository.
It needs lualatex (TeX Live) and gs on PATH.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from vector_images import ASSETS, ROOT, write_image_sets  # noqa: E402

LAYOUT_NAME = "LaTeXパネル理想配置-字形一覧-第25版.json"
DEFAULT_LAYOUT = os.path.join(os.path.dirname(ROOT), "TeXShop-audit", LAYOUT_NAME)

# The image sets of the LaTeX Panel's pictures, to list those the layout file no longer names.
PANEL_IMAGE_SET = re.compile(r"^[msga]n?\d+(v\d+)?$")


def stems_of(layout, kinds):
    """The stems of the layout file's images of the given kinds, each once, in the order the file first names them."""
    stems = []
    for group in layout["Groups"]:
        for button in group["Buttons"]:
            for shape in button["Shapes"]:
                image = shape.get("Image")
                if image is None:
                    sys.exit(f"{shape.get('ID', button.get('ID'))} has no Image in the layout file")
                kind = image.get("Kind")
                if kind == "none":
                    continue
                if kind not in ("existing", "redraw", "new", "shared"):
                    sys.exit(f"{shape.get('ID')} has an Image of unknown Kind {kind!r}")
                stem = image.get("Stem")
                if not stem or not re.fullmatch(r"[A-Za-z0-9]+", stem):
                    sys.exit(f"{shape.get('ID')} has an Image with no usable Stem: {stem!r}")
                if kind in kinds and stem not in stems:
                    stems.append(stem)
    return stems


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--layout", default=os.environ.get("LATEX_PANEL_LAYOUT", DEFAULT_LAYOUT),
                        help="the layout file (JSON); default: $LATEX_PANEL_LAYOUT, else %(default)s")
    parser.add_argument("--all", action="store_true",
                        help="write the existing and shared images too, not only the new and redrawn ones")
    parser.add_argument("--stems", help="write only these images (comma-separated stems the layout file names)")
    arguments = parser.parse_args()
    if not os.path.exists(arguments.layout):
        sys.exit(f"No layout file at {arguments.layout}: pass --layout or set LATEX_PANEL_LAYOUT")
    with open(arguments.layout, encoding="utf-8") as file:
        layout = json.load(file)
    stems = stems_of(layout, ("existing", "redraw", "new", "shared") if arguments.all else ("redraw", "new"))
    named = stems_of(layout, ("existing", "redraw", "new", "shared"))
    if arguments.stems:
        stems = [stem for stem in arguments.stems.split(",") if stem]
        unknown = [stem for stem in stems if stem not in named]
        if unknown:
            sys.exit(f"The layout file names no image {', '.join(unknown)}")
    with open(os.path.join(HERE, "latex-panel-images.tex"), encoding="utf-8") as file:
        drawings = file.read()
    with tempfile.TemporaryDirectory() as folder:
        # The drawings with the stems the layout file asks for, in its order.
        source = os.path.join(folder, "latex-panel-images.tex")
        with open(source, "w", encoding="utf-8") as file:
            file.write("\\def\\stems{" + ",".join(stems) + "}\n" + drawings)
        write_image_sets(source, stems, 30, 37)
    # Every stem the layout file names has its image set, for both appearances.
    missing = [stem for stem in named if not all(
        os.path.exists(os.path.join(ASSETS, f"{stem}.imageset", filename)) for filename in (f"{stem}.pdf", f"{stem}-dark.pdf"))]
    if missing:
        sys.exit(f"No image set with both appearances for {', '.join(missing)}: run with --all")
    others = sorted(name[:-len(".imageset")] for name in os.listdir(ASSETS)
                    if name.endswith(".imageset") and PANEL_IMAGE_SET.match(name[:-len(".imageset")])
                    and name[:-len(".imageset")] not in named)
    if others:
        print(f"Image sets the layout file no longer names (kept): {', '.join(others)}")
    # The pictures as large as their buttons allow (fit-latex-panel-images.py): the ones written now are fitted, the
    # others keep how they were fitted.
    subprocess.run([sys.executable, os.path.join(HERE, "fit-latex-panel-images.py"), "--layout", arguments.layout], check=True)


if __name__ == "__main__":
    main()
