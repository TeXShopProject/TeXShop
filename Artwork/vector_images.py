"""Write images that keep their vectors into Resources/Images.xcassets from a LaTeX source.

The source is typeset with LuaLaTeX twice, for the light and the dark appearance
(\\def\\mode{dark}). Each page becomes one PDF in the image set of its name, with the
letters turned into outlines by Ghostscript, so no font is embedded. Every image is made
and checked in a temporary folder before any image set is changed.

Used by ToolbarIcons/generate-toolbar-icons.py and LaTeXPanel/generate-latex-panel-images.py.
It needs lualatex (TeX Live) and gs on PATH.
"""
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "Resources", "Images.xcassets")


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


def png_pixels(path):
    """Width, height and the RGBA rows of an 8-bit RGBA PNG, as Ghostscript's pngalpha writes it."""
    with open(path, "rb") as file:
        data = file.read()
    width, height, depth, kind = struct.unpack(">IIBB", data[16:26])
    if depth != 8 or kind != 6:
        sys.exit(f"{os.path.basename(path)} is not an 8-bit RGBA PNG")
    compressed, position = b"", 8
    while position < len(data):
        length, tag = struct.unpack(">I4s", data[position:position + 8])
        if tag == b"IDAT":
            compressed += data[position + 8:position + 8 + length]
        position += 12 + length
    raw, stride, rows, previous = zlib.decompress(compressed), width * 4, [], bytearray(width * 4)
    for y in range(height):
        kind, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for x in range(stride):
            left = line[x - 4] if x >= 4 else 0
            up = previous[x]
            corner = previous[x - 4] if x >= 4 else 0
            if kind == 1:
                line[x] = (line[x] + left) & 255
            elif kind == 2:
                line[x] = (line[x] + up) & 255
            elif kind == 3:
                line[x] = (line[x] + (left + up) // 2) & 255
            elif kind == 4:
                guess = left + up - corner
                pick = min((abs(guess - left), 0, left), (abs(guess - up), 1, up), (abs(guess - corner), 2, corner))[2]
                line[x] = (line[x] + pick) & 255
        rows.append(line)
        previous = line
    return width, height, rows


def check(path, width, height):
    """Stop unless the PDF is one page that shows width x height pt from its origin, with something drawn on it."""
    # The page and the part of it shown, as the numbers the PDF gives, not rounded to pixels:
    # every MediaBox, and every CropBox if there is one, is 0 0 width height.
    with open(path, "rb") as file:
        data = file.read()
    for name in (b"MediaBox", b"CropBox"):
        for box in re.findall(rb"/" + name + rb"\s*\[([^\]]*)\]", data):
            try:
                numbers = [float(number) for number in box.split()]
            except ValueError:
                numbers = []
            if numbers != [0, 0, width, height]:
                sys.exit(f"{os.path.basename(path)} has a {name.decode()} of {box.decode(errors='replace')}, not 0 0 {width} {height}")
    if b"/MediaBox" not in data:
        sys.exit(f"{os.path.basename(path)} has no MediaBox")
    # Ghostscript draws the page as macOS shows it, at its CropBox, on a transparent ground:
    # one picture of width x height pixels, with some ink whatever its color (white in the dark images).
    with tempfile.TemporaryDirectory() as folder:
        run("gs", "-q", "-dSAFER", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pngalpha", "-r72", "-dUseCropBox",
            f"-sOutputFile={os.path.join(folder, 'page-%d.png')}", path)
        pages = sorted(os.listdir(folder))
        if len(pages) != 1:
            sys.exit(f"{os.path.basename(path)} has {len(pages)} pages, not one")
        shown_width, shown_height, rows = png_pixels(os.path.join(folder, pages[0]))
    if (shown_width, shown_height) != (width, height):
        sys.exit(f"{os.path.basename(path)} shows {shown_width} x {shown_height} pt, not {width} x {height} pt")
    if not any(row[x] for row in rows for x in range(3, len(row), 4)):
        sys.exit(f"{os.path.basename(path)} has nothing drawn on it")


def write_image_sets(source, names, width, height, old_names=None):
    """Typeset source (a .tex file) for both appearances and write page n into the image set names[n - 1].

    old_names maps a name to the file its image set held before (a PNG), which is removed; no other
    file is removed. A missing image set is made.
    """
    for tool in ("lualatex", "gs"):
        if shutil.which(tool) is None:
            sys.exit(f"{tool} is not on PATH")
    basename = os.path.basename(source)
    with tempfile.TemporaryDirectory() as work:
        shutil.copy(source, work)
        made = {}
        for mode in ("light", "dark"):
            run("lualatex", "-interaction=nonstopmode", "-halt-on-error", f"-jobname={mode}",
                f"\\def\\mode{{{mode}}}\\input{{{basename}}}", cwd=work)
            with open(os.path.join(work, f"{mode}.log"), encoding="utf-8", errors="replace") as log:
                pages = re.search(r"Output written on .*?\((\d+) pages?", log.read(), re.S)
            if pages is None or int(pages.group(1)) != len(names):
                sys.exit(f"{basename} must give {len(names)} pages, one for each of {', '.join(names)}")
            for page, name in enumerate(names, start=1):
                filename = f"{name}.pdf" if mode == "light" else f"{name}-dark.pdf"
                output = os.path.join(work, filename)
                run("gs", "-q", "-dSAFER", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                    "-dNoOutputFonts", "-dCompatibilityLevel=1.4",
                    # No dates, document ID or XMP, so that the same source gives the same files.
                    "-dOmitInfoDate", "-dOmitID", "-dOmitXMP",
                    f"-dFirstPage={page}", f"-dLastPage={page}",
                    f"-sOutputFile={output}", os.path.join(work, f"{mode}.pdf"))
                check(output, width, height)
                made[os.path.join(ASSETS, f"{name}.imageset", filename)] = output
        # Every image is made and checked: only now are the image sets changed.
        for target, output in made.items():
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(output, target)
    for name in names:
        folder = os.path.join(ASSETS, f"{name}.imageset")
        # The PNG this set held before; no other file is removed.
        old = os.path.join(folder, (old_names or {}).get(name, f"{name}.png"))
        if os.path.exists(old):
            os.remove(old)
        with open(os.path.join(folder, "Contents.json"), "w") as file:
            json.dump(contents(name), file, indent=2)
            file.write("\n")
    print(f"Wrote {len(names)} image sets in {ASSETS}")
