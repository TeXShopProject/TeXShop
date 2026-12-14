# TeXShop app icon

The gray-green background and subtle relief continue the existing artwork.
The lettering is traced from the classic round icon in
`Resources/DockIcons/round.png`, retaining its glyph shapes rather than
substituting a different font. No additional weight expansion is applied.
On the 1024-pixel fallback canvas, the lettering occupies approximately
663 × 343 pixels, matching the classic icon. It is shifted 4 pixels to the
right for optical centering (0.5 pixels at a 128-pixel display size); its vertical
position is unchanged.

The white-frame design (C) adds a 48-unit rim on the full-bleed artwork canvas.
Its white-to-silver gradient gives the edge subtle depth. The inner edge of the rim
and its highlight follow the outer shape that macOS 26 and later give app icons,
moved inward by 48 and 3 units, so the rim keeps its width round the corners; that
shape is not a circular arc. The fallback artwork uses the same outer shape. On the fallback
canvas, approximately 46 pixels on the left and 38 pixels on the right separate
the lettering from the inner edge of the frame. The unframed design (B) uses the same
lettering and placement.

- `TeXShop.icon`: Icon Composer source; macOS supplies the outer mask. Its
  layer list runs front to back: lettering first, opaque frame last. Verify
  the built app’s `Contents/Resources/TeXShop.icns` as well as the PNG preview.
- `DocumentIcons/`: Icon sets for the document icons in
  `Resources/DocumentIcons/` (`IconsTeX.icns`, `IconsPDF.icns`).
- `Icon-preview.png`: Fallback preview including standard icon padding.
- `GitHub-avatar.png`: Avatar with the same outer shape as the app icon, nearly
  filling the square, on a transparent background.
- `Classic-TeX-outline.json`: Traced classic lettering, in original canvas coordinates.
- `Icon-mask-outline.json`: The macOS 26 icon shape, and the same shape moved inward
  by the rim and its highlight, recorded by `trace-icon-mask.py` from an Icon
  Composer export.

Regenerate the white-frame design on macOS 13 or later from the repository root:

```sh
swift Artwork/generate-icon.swift
```

The command also writes `Resources/DockIcons/current.png` (a copy of the preview)
and the 512-pixel website icon `website/assets/texshop.png`. If a new macOS changes the icon shape, run
`python3 Artwork/trace-icon-mask.py` (Xcode 26 or later, Pillow, NumPy and SciPy)
before the Swift command.

Add `--no-frame` to the Swift command to generate B instead. The command also
updates the Icon Composer layer selection. To retrace the lettering, use
`python3 Artwork/trace-classic-lettering.py`; its dependencies are documented
in the script. Ordinary regeneration uses the stored outlines and needs no
tracing dependencies.

The Xcode target uses `TeXShop.icon` and the app-icon name `TeXShop`.
Deploying the website and uploading the avatar are separate steps.

# Toolbar images of the typeset buttons

`ToolbarIcons/typeset-icons.tex` draws the images of the toolbar buttons that
typeset with one engine or tool: plain TeX, LaTeX, BibTeX, MakeIndex, MetaPost
and MetaFont. Each is a 32 × 32 pt PDF that keeps its vectors in
`Resources/Images.xcassets`, with a second PDF for the dark appearance, so the
buttons are sharp at every scale. The texts are in TeX Gyre Heros at one size,
made smaller only where they would not fit; META POST and META FONT are in the
demibold of the font of their logos (`logod10`). The letters are turned into
outlines, so no font is embedded.

Regenerate the image sets from the repository root:

```sh
python3 Artwork/ToolbarIcons/generate-toolbar-icons.py
```

It needs `lualatex` from TeX Live (with TeX Gyre Heros and mflogo) and `gs`
on `PATH`.

# Pictures of the LaTeX Panel buttons

`LaTeXPanel/latex-panel-images.tex` draws what the buttons of the Math, Symbols
and Greek pages of the LaTeX Panel insert, as TeX sets it in Computer Modern and
the AMS fonts. Each is a 30 × 37 pt PDF in `Resources/Images.xcassets`, with a
second PDF for the dark appearance: `m1`–`m55` for Math, `s11`–`s55` for Symbols
and `g1`–`g41` for Greek, numbered as the entries of their groups in the
`completion.plist` TeXShop came with (`Tests/Fixtures/LaTeXPanelBundledCompletion.plist`)
from 1. A symbol is set at one size and made smaller only where it would not fit.

The first ten entries of Symbols (the braces from `\{` to `\Bigg\{`, `\}`, `\left[`,
`\right]`, `|` and `\|`) are no longer buttons. The first row of the Symbols page has
eight bracket keys instead, `s56`–`s63` (parentheses, braces, square brackets, angle
brackets, `|`, `\|`, floor and ceiling), whose shapes are chosen in the menu at their
corner. Each has six pictures: the pair as it is, then `v2`–`v5` for `\big`, `\Big`,
`\bigg` and `\Bigg`, all at one size so that the sizes can be told apart and `\Bigg`
fits the picture, and `v6` for `\left` … `\right`, the two words in small typewriter
type each followed by its bracket. `Tests/run-latex-panel-delimiter-images.py` checks
them.

The other shapes that some buttons offer in the menu at their corner follow, named
after the button's own image with `v` and the number of the shape (`m7v2` for
`\varnothing`, `s45v2` and `s45v3` for `\leq` and `\leqq`), in the order of `VARIANTS`
in `generate-latex-panel-images.py`, then the bracket keys (`PAIRS`);
`Resources/LaTeXPanel/DefaultButtons.plist` lists the same shapes with their commands.

Regenerate the image sets from the repository root:

```sh
python3 Artwork/LaTeXPanel/generate-latex-panel-images.py
```

It needs `lualatex` from TeX Live and `gs` on `PATH`. Both scripts share
`vector_images.py`, which makes and checks every image in a temporary folder
before any image set is changed.
