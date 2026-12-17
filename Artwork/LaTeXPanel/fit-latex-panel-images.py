#!/usr/bin/env python3
"""Make each picture of the LaTeX Panel's buttons as large as its button allows.

The pictures come out of generate-latex-panel-images.py set at one size of letter (20 bp), on a page of 30 x 37 pt,
made smaller only where they are too large. So a small symbol or a short word filled little of its button. This
script changes every picture of the layout file in Resources/Images.xcassets (both appearances) so that what is
drawn (its ink, measured by Ghostscript) is as large as fits in its button, leaving INSET on every side:

- the page becomes the size of the cells of the page of the panel the button is on (CELLS), so that the picture
  is drawn at its size, never made smaller by the button;
- symbols of one kind (KINDS: the Greek letters, the relations, the binary operators, the arrows, ...) are made
  larger by one factor, so that they keep the sizes they have to each other: the largest that lets SHARE of them fit,
  so that a few large ones do not make the others small; one that does not fit at that factor is made as large as
  fits. A symbol of no kind (\\sqrt{x}, Q.E.D., a word) stands alone and is made as large as fits. None is made more
  than MOST times as large as it would be set at 20 bp, so that a dot does not become a disk;
- on a button with a menu of shapes, it keeps clear of the chevron in the lower right corner (CHEVRON): it is
  as large as it can be either left of the chevron or above it, whichever is larger;
- symbols of one kind stand on one baseline (measured by TeX: \\baseat), so that each keeps its height above or
  below it, as \\ldots on the baseline and \\cdots on the axis; a symbol that stands alone is centered;
- a superscript and a subscript stand on the top and the bottom of their buttons (SCRIPT);
- pictures whose marks or guides have their places (KEPT: the steps of the sizes of brackets, the marks D and T, the
  guides of spaces) are left as they are set;
- the shapes of one button whose sizes tell them apart (\\int, \\dint and \\tint; \\frac and \\dfrac; \\displaystyle and \\textstyle; not the sizes of brackets,
  which their titles tell apart) are made larger by one factor, the smallest any of them allows.

Each changed PDF records in its document information (/LaTeXPanelFit) how it was changed from the picture as set,
and the box of its ink as set, so running this again starts from that picture: the result is the same however many times it runs, and a picture
generate-latex-panel-images.py writes anew is fitted when this runs after it.

Run from the repository root, after generate-latex-panel-images.py:
    python3 Artwork/LaTeXPanel/fit-latex-panel-images.py [--layout path/to/layout.json] [--stems a,b] [--report]
It needs gs on PATH and pypdf.
"""
import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys

from pypdf import PdfReader, PdfWriter, Transformation
from pypdf.generic import RectangleObject

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASSETS = os.path.join(ROOT, "Resources", "Images.xcassets")
DEFAULT_LAYOUT = os.path.join(os.path.dirname(ROOT), "TeXShop-audit", "LaTeXパネル理想配置-字形一覧-第25版.json")

# The cells of the pages, in points, as the panel lays them out (the narrowest and lowest of the languages): the pages
# of symbols, and the pages of words that have pictures.
SYMBOL_CELL = (32, 37)
CELLS = {"Functions": (71, 35), "Customized": (71, 35), "Environments": (105, 31), "Typeface": (107, 31),
         "Chemistry": (105, 35), "Enclosures": (113, 35), "Numbering": (57, 35)}
SYMBOL_PAGES = ("Math", "Greek", "Symbols", "ArrowsLogic", "International")
INSET = 2.0
MOST = 3.5
# The share of the symbols of one kind that fit at its factor.
SHARE = 0.85
# The kinds of symbols, by the command of the shape (the first that matches), and the pages whose pictures are all of
# one kind (letters, numbers).
PAGE_KINDS = {"Greek": "letter", "International": "international", "Numbering": "number"}
KINDS = [
    ("delimiter", r"^\s*(?:\(|\[|\\\{|\\langle|\\lvert|\\lVert|\\lfloor|\\lceil)"),
    # The brackets that grow with what they hold (\left ... \right of the bracket keys): one size, the same ab inside.
    ("leftright", r"^\s*\\left\s*(?:\(|\[|\\\{|\\langle|\||\\\||\\lfloor|\\lceil)\s*#SEL##INS#\s*\\right(?![a-z.])"),
    ("bigop", r"\\[dt]?(?:sum|prod|coprod|int|iint|iiint|iiiint|oint|idotsint)(?![A-Za-z])|\\big(?:cup|cap|oplus|otimes|odot|uplus|sqcup|vee|wedge)(?![A-Za-z])"),
    ("accent", r"\\(?:hat|tilde|bar|vec|dot|ddot|dddot|check|breve|acute|grave|mathring)\{"),
    ("wide", r"\\(?:widehat|widetilde|overline|underline|overbrace|underbrace|overrightarrow|overleftarrow|overleftrightarrow|overset|underset)\{"),
    ("longarrow", r"\\x[A-Za-z]*(?:arrow|harpoon|mapsto)|\\[Ll]ong[a-z]*(?:arrow|mapsto)|\\(?:implies|impliedby|iff)(?![A-Za-z])"),
    ("arrow", r"arrow|harpoon|\\mapsto|\\implies|\\impliedby|\\iff(?![A-Za-z])|\\to(?![A-Za-z])|\\gets(?![A-Za-z])|\\leadsto|\\multimap"),
    ("dots", r"\\(?:[lcvda]?dots|therefore|because)(?![A-Za-z])"),
    ("binop", r"\\(?:pm|mp|times|div|cdot|centerdot|circ|bullet|ast|star|oplus|ominus|otimes|oslash|odot|uplus|cap|cup|sqcap|sqcup|setminus|smallsetminus|land|lor|wedge|vee|dagger|ddagger|amalg|dotplus|wr|bigcirc|diamond)(?![A-Za-z])"),
    ("relation", r"\\(?:n?(?:eq|leq?q?|geq?q?|less|gtr|ll|gg|lll|ggg|equiv|approx|sim|simeq|cong|propto|in|ni|notin|subset|supset|subseteqq?|supseteqq?|subsetneqq?|supsetneqq?|Subset|Supset|mid|parallel|perp|prec|succ|preceq|succeq|vdash|models|dashv|asymp|doteq|coloneqq|eqqcolon|lesssim|gtrsim|neq|ne|le|ge|neareq|fallingdotseq|risingdotseq|thicksim|thickapprox|backsim|shortmid|shortparallel|sqsubseteq|sqsupseteq|bowtie|smile|frown|nmid|nparallel|notparallel))(?![A-Za-z])"),
    ("logic", r"\\(?:forall|exists|nexists|neg|lnot|top|bot)(?![A-Za-z])"),
    ("figure", r"\\(?:triangle|vartriangle|bigtriangleup|bigtriangledown|square|blacksquare|angle|measuredangle|sphericalangle|emptyset|varnothing|infty|nabla|partial|prime|degree|circledcirc|Box|Diamond|diamondsuit|heartsuit|clubsuit|spadesuit)(?![A-Za-z])"),
]
KINDS = [(name, re.compile(pattern)) for name, pattern in KINDS]
# The drawings whose marks or guides have their places, by the macro that draws them in latex-panel-images.tex
# (\img{stem}{\macro...}) or latex-panel-images-inhouse.tex (\macro{stem}{mark}...): left as they are set.
KEPT = re.compile(r"\\img\{([A-Za-z0-9]+)\}\{\\(?:sizedpair|sizedmath|mathsize|guides|marked\{[^}])"
                  r"|\\(?:stemmathmarkedimg\{([A-Za-z0-9]+)\}\{[^}]|stemmath(?:fill|guides|phantom)img\{([A-Za-z0-9]+)\})")
# The corner a button with a menu of shapes keeps for its chevron (TSLaTeXPanelVariantCorner is 11 points; the
# chevron is drawn in the middle of it): what is drawn stays left of x = width - CHEVRON[0] or above y = CHEVRON[1].
CHEVRON = (10.0, 9.0)
# The kinds whose height above or below the baseline means something (\\ldots low, \\cdots on the axis, the descender
# of a letter): they stand on one baseline. The others (accents over a letter, wide accents, big operators, figures)
# are centered, each as a whole.
BASELINE_KINDS = {"letter", "international", "number", "dots", "binop", "relation", "logic", "delimiter", "arrow", "longarrow"}
BRACKET_CORNER = (11.0, 11.0)
# The commands of shapes told apart by their size: a d or t form (\\dfrac, \\tint) or a math style, which makes the shapes
# of its button share one factor.
SIZED = re.compile(r"\\[dt](?:sum|prod|coprod|int|iint|iiint|oint|frac|binom|bun|Bun)(?![A-Za-z])"
                   r"|\\(?:display|text|script|scriptscript)style(?![A-Za-z])")


def kept_stems():
    """The stems of the drawings left as they are set (KEPT), and of the sizes of the bracket keys (\\sizedpairs; the
    pair as it is, shown on the key, is made as large as the other symbols)."""
    found = set()
    for name in ("latex-panel-images.tex", "latex-panel-images-inhouse.tex"):
        path = os.path.join(HERE, name)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as file:
            text = re.sub(r"(?<!\\)%.*", "", file.read())
        for match in KEPT.finditer(text):
            found.update(stem for stem in match.groups() if stem)
        for stem in re.findall(r"\\sizedpairs\{([A-Za-z0-9]+)\}", text):
            found.update(f"{stem}v{n}" for n in range(2, 7))
    return found


# The size of letter of the drawings not set at 20 bp, by the macro of latex-panel-images.tex (\\img{stem}{\\macro...}):
# symbols of one kind are compared as if all were set at 20 bp.
SET_SIZES = {"arrow": 12, "logicarrow": 12, "script": 13}


# A superscript or subscript (\\script of latex-panel-images.tex) shows where it goes: it stands on the top or the
# bottom of the button, the side it was set on, and is at most SCRIPT of the height inside the button, so that the
# two are told apart.
SCRIPT = 0.55


def script_stems():
    """The stems drawn as a superscript or subscript (\\script)."""
    path = os.path.join(HERE, "latex-panel-images.tex")
    if not os.path.exists(path):
        return set()
    with open(path, encoding="utf-8") as file:
        text = re.sub(r"(?<!\\)%.*", "", file.read())
    return set(re.findall(r"\\img\{([A-Za-z0-9]+)\}\{\\script\{", text))


def set_sizes():
    """The size of letter each stem is set at, where it is not 20 bp."""
    path = os.path.join(HERE, "latex-panel-images.tex")
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as file:
        text = re.sub(r"(?<!\\)%.*", "", file.read())
    return {stem: SET_SIZES[macro] for stem, macro in re.findall(r"\\img\{([A-Za-z0-9]+)\}\{\\([a-zA-Z]+)", text)
            if macro in SET_SIZES}


# How the drawings say where their baselines are (\\baseat of latex-panel-images.tex and the in-house file, with
# \\measure defined): the TeX files typeset once more, with nothing written but the log.
INHOUSE_KIND_OF_MACRO = {"stemimg": "base", "stemchemimg": "chem", "stemchemlowimg": "chem"}


def measured_baselines(stems):
    """How high above the bottom of its page as set the baseline of each picture is, in bp, where its drawing says."""
    import tempfile
    found = {}
    runs = []
    intl = os.path.join(HERE, "latex-panel-images.tex")
    inhouse = os.path.join(HERE, "latex-panel-images-inhouse.tex")
    with open(intl, encoding="utf-8") as file:
        text = re.sub(r"(?<!\\)%.*", "", file.read())
    drawn = set(re.findall(r"\\img\{([A-Za-z0-9]+)\}", text))
    drawn |= {f"{stem}{suffix}" for stem in re.findall(r"\\sizedpairs\{([A-Za-z0-9]+)\}", text) for suffix in ("", "v2", "v3", "v4", "v5")}
    mine = [stem for stem in stems if stem in drawn]
    if mine:
        runs.append(("lualatex", "latex-panel-images.tex", intl, "", mine))
    if os.path.exists(inhouse):
        with open(inhouse, encoding="utf-8") as file:
            text = re.sub(r"(?<!\\)%.*", "", file.read())
        macros = dict((stem, macro) for macro, stem in re.findall(r"\\(stem[a-z]*img)\{([A-Za-z0-9]+)\}", text))
        for kind in ("base", "chem", "math"):
            mine = [stem for stem in stems if stem in macros and stem not in drawn
                    and INHOUSE_KIND_OF_MACRO.get(macros[stem], "math") == kind]
            if mine:
                runs.append(("uplatex", "latex-panel-images-inhouse.tex", inhouse, "\\def\\kind{" + kind + "}", mine))
    for engine, name, path, prefix, mine in runs:
        with tempfile.TemporaryDirectory() as folder, open(path, encoding="utf-8") as file:
            with open(os.path.join(folder, name), "w", encoding="utf-8") as out:
                out.write(prefix + "\\def\\measure{}\\def\\stems{" + ",".join(mine) + "}\n" + file.read())
            subprocess.run([engine, "-interaction=nonstopmode", "-halt-on-error", name], cwd=folder,
                           capture_output=True, env=dict(os.environ, max_print_line="1000"))
            log = os.path.join(folder, name[:-4] + ".log")
            if not os.path.exists(log):
                sys.exit(f"{engine} wrote no log for {name}")
            with open(log, encoding="utf-8", errors="replace") as file:
                for stem, points in re.findall(r"LATEXPANELBASE (\w+) (-?[\d.]+)pt", file.read()):
                    found.setdefault(stem, float(points) * 72 / 72.27)
    return found


# The shapes that stand alone, apart from their kind: the IPA of International (a word, not a letter), and a big
# operator with its limits (boxes above and below), which is not drawn as large as the operator alone.
ALONE = re.compile(r"\\textipa(?![A-Za-z])|\\[dt]?(?:sum|prod|coprod|int|iint|iiint|oint|bigcup|bigcap)\s*_")


def kind_of(page, command):
    """The kind of a shape, or none for a symbol that stands alone."""
    if ALONE.search(command):
        return None
    if page in PAGE_KINDS:
        return PAGE_KINDS[page]
    for name, pattern in KINDS:
        if pattern.search(command):
            return name
    return None


def ink(path):
    """The box of what the PDF draws, in its own coordinates."""
    output = subprocess.run(["gs", "-q", "-dNOPAUSE", "-dBATCH", "-sDEVICE=bbox", path],
                            capture_output=True, text=True).stderr
    found = re.search(r"%%HiResBoundingBox: ([-\d.]+) ([-\d.]+) ([-\d.]+) ([-\d.]+)", output)
    if not found:
        sys.exit(f"Ghostscript measured nothing in {path}")
    return tuple(float(value) for value in found.groups())


def record(path):
    """What the PDF records of its fitting: (scale, dx, dy) from the picture as set, and the ink box as set; none for
    a picture as set."""
    info = PdfReader(path).metadata or {}
    value = info.get("/LaTeXPanelFit")
    if not value:
        return None
    values = json.loads(value)
    return tuple(values[:3]), tuple(values[3:7]), (values[7] if len(values) > 7 else None)


def applied(path):
    """How the PDF was changed from the picture as set: (scale, dx, dy)."""
    found = record(path)
    return found[0] if found else (1.0, 0.0, 0.0)


def placement(box, cell, variant):
    """The scale (from the picture as set) and the place of the ink box `box` (as set) in a page of `cell`."""
    width, height = box[2] - box[0], box[3] - box[1]
    cw, ch = cell

    def fit(left, bottom, right, top):
        return min((right - left) / max(width, 0.01), (top - bottom) / max(height, 0.01)), (left, bottom, right, top)

    areas = [fit(INSET, INSET, cw - INSET, ch - INSET)]
    if variant:
        whole_scale, whole = areas[0]
        # The whole button, if the ink centered there stays clear of the chevron; else left of it or above it.
        x1 = (cw + width * whole_scale) / 2
        y0 = (ch - height * whole_scale) / 2
        if x1 > cw - CHEVRON[0] and y0 < CHEVRON[1]:
            areas = [fit(INSET, INSET, cw - CHEVRON[0], ch - INSET), fit(INSET, CHEVRON[1], cw - INSET, ch - INSET)]
    return max(areas)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--layout", default=os.environ.get("LATEX_PANEL_LAYOUT", DEFAULT_LAYOUT))
    parser.add_argument("--stems", help="fit only these pictures (comma-separated stems; the shapes of their buttons are measured too)")
    parser.add_argument("--report", action="store_true", help="say how full each button is, and change nothing")
    arguments = parser.parse_args()
    with open(arguments.layout, encoding="utf-8") as file:
        layout = json.load(file)

    # Each stem: the cell it is shown in (the smallest of the pages that show it), whether a button with a menu shows
    # it, and the buttons whose shapes share one factor.
    cells, variant, families, kinds = {}, {}, [], {}
    kept = kept_stems()
    for group in layout["Groups"]:
        name = group["Name"]
        cell = SYMBOL_CELL if name in SYMBOL_PAGES else CELLS.get(name)
        for button in group["Buttons"]:
            if not button:
                continue
            stems = []
            for shape in button["Shapes"]:
                image = shape.get("Image") or {}
                stem = image.get("Stem")
                if not stem or image.get("Kind") == "none" or stem in kept:
                    continue
                if cell is None:
                    sys.exit(f"No cell size for the page {name} of {shape['ID']}: add it to CELLS")
                old = cells.get(stem)
                cells[stem] = cell if old is None else (min(old[0], cell[0]), min(old[1], cell[1]))
                kind = kind_of(name, shape.get("Command", ""))
                if kind:
                    kinds.setdefault(kind, set()).add(stem)
                variant[stem] = variant.get(stem, False) or len(button["Shapes"]) >= 2
                stems.append(stem)
            if len(stems) >= 2 and any(SIZED.search(shape.get("Command", "")) for shape in button["Shapes"]):
                families.append(sorted(set(stems)))

    def light(stem):
        return os.path.join(ASSETS, f"{stem}.imageset", f"{stem}.pdf")

    missing = [stem for stem in cells if not os.path.exists(light(stem))]
    if missing:
        sys.exit(f"No image set for {', '.join(missing)}")

    # The ink of each picture as it was set: measured now, and taken back through what was applied.
    # (A fitted picture keeps the box as it was measured before its first fitting, so that the result does not move
    # by what Ghostscript measures differently each time.)
    def measure(stem):
        found = record(light(stem))
        return found[1] if found else ink(light(stem))

    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        boxes = dict(zip(cells, pool.map(measure, cells)))
    # The baseline of each picture as set: kept in its record, else measured by TeX.
    baselines = {}
    for stem in cells:
        found = record(light(stem))
        if found and found[2] is not None:
            baselines[stem] = found[2]
    unknown = [stem for stem in cells if stem not in baselines]
    if unknown:
        baselines.update(measured_baselines(unknown))
    fits = {stem: placement(boxes[stem], cells[stem], variant[stem])[0] for stem in cells}
    # The factor of each kind, as if every picture were set at 20 bp (so a factor of 20 bp is the factor of a picture
    # set at 12 bp times 12/20); a picture of two kinds takes the smaller, one of none its own.
    sizes = set_sizes()
    ratio = {stem: 20 / sizes.get(stem, 20) for stem in cells}
    factors = {}
    for kind, stems in kinds.items():
        ordered = sorted(fits[stem] / ratio[stem] for stem in stems)
        factor = ordered[min(len(ordered) - 1, int(len(ordered) * (1 - SHARE)))]
        for stem in stems:
            factors[stem] = min(factors.get(stem, factor), factor)
    scales = {stem: min(MOST * ratio[stem], factors[stem] * ratio[stem] if stem in factors else fits[stem], fits[stem])
              for stem in cells}
    # Symbols of one kind stand on one baseline, where every picture of the kind says where its baseline is: the
    # factor is made smaller where the kind, so placed, would be taller than the button, and the kind is centered
    # as a whole. Each picture keeps its height above or below the baseline (\\ldots low, \\cdots on the axis).
    # The lowest a picture may go: above the chevron where it reaches as far right as the chevron (the bracket keys keep
    # clear of the whole 11 pt corner, where the steps of their sizes are drawn), else the inset.
    def corner(stem):
        return BRACKET_CORNER if stem in kinds.get("delimiter", ()) else CHEVRON

    def lowest(stem, scale):
        if not variant[stem]:
            return INSET
        right = (cells[stem][0] + (boxes[stem][2] - boxes[stem][0]) * scale) / 2
        return corner(stem)[1] if right > cells[stem][0] - corner(stem)[0] else INSET

    lines = {}
    for kind, stems in kinds.items():
        if kind not in BASELINE_KINDS or not all(stem in baselines for stem in stems):
            continue
        usual = [stem for stem in stems if scales[stem] >= factors[stem] * ratio[stem] - 1e-9]
        if not usual:
            continue

        def band(shrink):
            """The lowest and the highest the baseline of the kind may be, at the scales times shrink."""
            low = max(lowest(stem, scales[stem] * shrink) - (boxes[stem][1] - baselines[stem]) * scales[stem] * shrink
                      for stem in usual)
            high = min(cells[stem][1] - INSET - (boxes[stem][3] - baselines[stem]) * scales[stem] * shrink for stem in usual)
            return low, high

        shrink = 1.0
        if band(1.0)[0] > band(1.0)[1]:
            small, large = 0.0, 1.0
            for _ in range(40):
                middle = (small + large) / 2
                small, large = (middle, large) if band(middle)[0] <= band(middle)[1] else (small, middle)
            shrink = small
            for stem in stems:
                scales[stem] = min(scales[stem], factors[stem] * ratio[stem] * shrink)
        low, high = band(shrink)
        for stem in stems:
            lines.setdefault(stem, (low + high) / 2)
    for family in families:
        common = min(scales[stem] for stem in family)
        for stem in family:
            scales[stem] = common
    scripts = script_stems() & set(cells)
    for stem in scripts:
        scales[stem] = min(scales[stem], SCRIPT * (cells[stem][1] - 2 * INSET) / (boxes[stem][3] - boxes[stem][1]))

    chosen = cells if not arguments.stems else [stem for stem in arguments.stems.split(",") if stem]
    if arguments.report:
        for stem in sorted(cells, key=lambda s: fullness(boxes[s], cells[s], applied(light(s))[0])):
            print(f"{stem}\t{cells[stem][0]}x{cells[stem][1]}\t{fullness(boxes[stem], cells[stem], applied(light(stem))[0]):.2f}")
        return
    changed = 0
    for stem in chosen:
        if stem not in cells:
            sys.exit(f"The layout file names no picture {stem}")
        box, cell = boxes[stem], cells[stem]
        largest, area = placement(box, cell, variant[stem])
        scale = scales[stem]
        width, height = (box[2] - box[0]) * scale, (box[3] - box[1]) * scale
        left, bottom, right, top = area
        x = (left + right - width) / 2 - box[0] * scale
        y = (bottom + top - height) / 2 - box[1] * scale
        if stem in scripts:
            # On the side it was set on (the pictures as set are 37 pt high).
            y = (top - height if (box[1] + box[3]) / 2 > 37 / 2 else bottom) - box[1] * scale
        elif stem in lines:
            # On the baseline of its kind, the kind centered in the button; moved only as far as it must to stay in.
            y = lines[stem] - baselines[stem] * scale
            y = min(max(y, lowest(stem, scale) - box[1] * scale), cell[1] - INSET - box[3] * scale)
        for appearance in ("", "-dark"):
            path = os.path.join(ASSETS, f"{stem}.imageset", f"{stem}{appearance}.pdf")
            old_scale, old_dx, old_dy = applied(path)
            if abs(old_scale - scale) < 1e-6 and abs(old_dx - x) < 1e-4 and abs(old_dy - y) < 1e-4 \
                    and [float(v) for v in PdfReader(path).pages[0].mediabox] == [0, 0, cell[0], cell[1]]:
                continue
            writer = PdfWriter(clone_from=path)
            page = writer.pages[0]
            # Back to the picture as set, then to its new place.
            page.add_transformation(Transformation().translate(-old_dx, -old_dy).scale(1 / old_scale)
                                    .scale(scale).translate(x, y))
            page.mediabox = RectangleObject([0, 0, cell[0], cell[1]])
            page.cropbox = RectangleObject([0, 0, cell[0], cell[1]])
            writer.add_metadata({"/LaTeXPanelFit": json.dumps([round(scale, 6), round(x, 4), round(y, 4)] + [round(v, 4) for v in box]
                                                                + [round(baselines[stem], 4) if stem in baselines else None])})
            with open(path, "wb") as file:
                writer.write(file)
            changed += 1
    print(f"Fitted {changed} PDFs of {len(chosen)} pictures")


def fullness(box, cell, scale):
    """How near the ink comes to the inside of the button: 1 when it touches two opposite sides of it."""
    return max((box[2] - box[0]) * scale / (cell[0] - 2 * INSET), (box[3] - box[1]) * scale / (cell[1] - 2 * INSET))


if __name__ == "__main__":
    main()
