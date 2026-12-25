# TeXShop app icon

`TeXShop.icon` is the Icon Composer source of the app icon, by tylermixa
([#121](https://github.com/TeXShopProject/TeXShop/issues/121)): the lettering of
the icon of 6.01 in Liquid Glass on the same gray-green, with versions of its own
for the dark, clear and tinted appearances. macOS supplies the outer shape, the
edge and the shadows. The Xcode target uses it under the app-icon name `TeXShop`.

`Resources/DockIcons/current.png` (the choice in `Settings › General`) and
`Icon-preview.png` are its default appearance, 824 pixels wide on a canvas of 1024
pixels; the icons of the help, `texshop-icon.png` and `texshop-icon-small.png`,
come from the same picture. Export it with Icon Composer's `ictool`, then scale it
to 824 pixels and center it on the canvas (228 of 240 and 76 of 80 pixels for the help):

```sh
"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
  "$PWD/Artwork/TeXShop.icon" --export-image --output-file "$PWD/icon.png" \
  --platform macOS --rendition Default --width 1024 --height 1024 --scale 1
```

`DockIconColors/` has the same icon in the seven other colors that `Settings › General`
offers for the Dock, also by tylermixa. Only the background of the default appearance and the
lettering of the dark one differ. `Scripts/build-dock-icon-colors.sh` compiles each into a small
bundle when TeXShop is built. To add a color, put its `.icon` in the folder and add its name to
`TSDockIconColors` and `TSDockIconColorTitles` (`Sources/App/TSDockIcon.h`), to
`SettingsDock.strings` of every language and to the files of the build phase
`Build Dock Icon Colors`, and in the tests to `Tests/Fixtures/SettingsDockLabels.json` and the
colors listed in `Tests/SettingsProductShell.m`. `Tests/run-dock-icon-colors.py`,
`Tests/run-settings-ui-wording.py` and `Tests/run-settings-product-shell.py` check them.

- `DocumentIcons/`: Icon sets for the document icons in
  `Resources/DocumentIcons/` (`IconsTeX.icns`, `IconsPDF.icns`).

# The icon of 6.00 and 6.01, with a white frame

It can still be chosen in `Settings › General` (`Resources/DockIcons/framed.png`),
and the avatar uses it.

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

- `TeXShop-6.01.icon`: Icon Composer source; macOS supplies the outer mask. Its
  layer list runs front to back: lettering first, opaque frame last.
- `GitHub-avatar.png`: Avatar with the same outer shape, nearly
  filling the square, on a transparent background.
- `Classic-TeX-outline.json`: Traced classic lettering, in original canvas coordinates.
- `Icon-mask-outline.json`: The macOS 26 icon shape, and the same shape moved inward
  by the rim and its highlight, recorded by `trace-icon-mask.py` from an Icon
  Composer export.

Regenerate the white-frame design on macOS 13 or later from the repository root:

```sh
swift Artwork/generate-icon.swift
```

The command also writes `Resources/DockIcons/framed.png`. If a new macOS changes the icon shape, run
`python3 Artwork/trace-icon-mask.py` (Xcode 26 or later, Pillow, NumPy and SciPy)
before the Swift command.

Add `--no-frame` to the Swift command to generate B instead. The command also
updates the Icon Composer layer selection. To retrace the lettering, use
`python3 Artwork/trace-classic-lettering.py`; its dependencies are documented
in the script. Ordinary regeneration uses the stored outlines and needs no
tracing dependencies.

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

`LaTeXPanel/latex-panel-images.tex` draws what the buttons of the symbol pages of
the LaTeX Panel insert, as TeX sets it in Computer Modern and the AMS fonts. Each
is a 30 × 37 pt PDF in `Resources/Images.xcassets`, with a second PDF for the dark
appearance. A symbol is set at one size and made smaller only where it would not
fit.

Which pictures there are comes from the layout of the panel, the JSON file that
`Tests/make-latexpanel-catalog.py` also makes `Resources/LaTeXPanel/DefaultButtons.plist`
from: each shape names its picture (`Image.Stem`) and says whether it is drawn
anew, redrawn, kept as it is, shared with another shape or shown as text
(`Image.Kind`). The TeX file has one `\img{stem}{…}` for each picture; a picture
the layout names and the TeX file does not draw stops the run.

The bracket keys of the Symbols page draw their pair as it is, then `\big`, `\Big`,
`\bigg` and `\Bigg` at one scale and on one baseline, with zero to four short
ticks in the lower left telling the size, and `\left` … `\right` in small
typewriter type. `Tests/run-latex-panel-delimiter-images.py` checks them.

Regenerate the image sets from the repository root:

```sh
python3 Artwork/LaTeXPanel/generate-latex-panel-images.py --layout <layout JSON>
```

Without `--layout` (or `LATEX_PANEL_LAYOUT`) the layout is looked for next to the
repository. Only the pictures drawn anew or redrawn are written unless `--all` is
given. It needs `lualatex` from TeX Live and `gs` on `PATH`. Both scripts share
`vector_images.py`, which makes and checks every image in a temporary folder
before any image set is changed.
