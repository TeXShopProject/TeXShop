# Parts of macOS that are not public

TeXShop uses the public interfaces of macOS, with eight deliberate exceptions. Each
one keeps something users see, which no public interface gives (decided on
2026-11-30). They are not documented by Apple and may change with any update of
macOS, so each has to be checked after each major update, including its betas.
Where a part is missing or has changed, TeXShop does not fail: it shows what the
public interfaces give, as listed below.

| Exception | What users get | Without it |
| --- | --- | --- |
| [Tool tips of links](#tool-tips-of-links-in-the-preview) | Only TeXShop's link popup over a link | PDFKit's tool tip "Go to page n" shows over the popup |
| [Dark Preview](#layers-of-pdfkits-page-views-in-a-dark-preview) | Pages that do not flash white; a selection and found text that stay visible | Pages flash white when scrolled or zoomed; selections are dim on dark pages |
| [Blur under the band in full screen](#appkits-blur-under-the-band-in-full-screen) | Preview and source end at the same height under the toolbar | The Preview's blur hangs 16 points below the band |
| [Spelling and Grammar panel](#the-spelling-and-grammar-panel) | A suggestion clicked in the panel goes into the replacement field; the field and Change All line up with the panel | The suggestion has to be typed; the row may not line up |
| [Unicode block names](#unicode-block-names-of-the-character-viewer) | Block names in the language of the interface | English block names |
| [SF Mono as the source font](#the-monospaced-system-font-as-the-source-font) | SF Mono, the font of Xcode and Terminal, as the default source font, kept in the settings | Menlo |
| [SF Mono in the Font panel](#sf-mono-in-the-font-panel) | SF Mono can be chosen in the Font panel like any other font | SF Mono is not in the Font panel; Restore Default still gives the source SF Mono |
| [Line of the toolbar at the divider](#the-line-of-the-toolbar-at-the-divider-of-the-single-window) | In the single window (macOS 26 and later), the line of the toolbar at the divider meets the background of the Preview | A strip of the source's color between that line and the Preview's background |

The steps for an update of macOS are in
[After each major update of macOS](#after-each-major-update-of-macos).

## Tool tips of links in the Preview

| | |
| --- | --- |
| Private part | `PDFPageView`, PDFKit's view of a page, and its own `-view:stringForToolTip:point:userData:` |
| Used by | Link popups of the Preview (#17, #30) |
| Code | `Sources/Preview/TSLinkPreviewView.m` (`TSLinkPreviewInstallToolTipFilter`), `-showsLinkPreviewForAnnotation:` in `Sources/Preview/MyPDFKitView.m` |
| Test | `Tests/run-pinned-link-preview.py` |

PDFKit shows "Go to page n" as a tool tip over a link, a moment after TeXShop's
popup has appeared, and over it. TeXShop replaces that method of the page view
once, when the first Preview is made: for a link whose popup is shown, it returns no
tool tip; for any other link, or when link popups are off, PDFKit's own tool tip is
shown. The method is replaced only when the class has it itself, with the types of
`NSViewToolTipOwner`; otherwise nothing is replaced and tool tips are PDFKit's.

When it breaks: the yellow tool tip shows next to or over the popup of an internal
link. The test fails with "PDFKit's page view has a tool tip method" or "internal link
gets no PDFKit tool tip while popups are on".

## Layers of PDFKit's page views in a dark Preview

| | |
| --- | --- |
| Private part | The subviews of PDFKit's document view whose class name contains `Page`; the layers inside them whose class names contain `Tile` and `SelectionEffect`; `-didAddSubview:` of the class of the document view |
| Used by | The Appearance item of the Preview and of Experiment, when pages are shown dark |
| Code | `Sources/Preview/TSPreviewAppearance.h` (`TSPreparePreviewPageLayers`, `TSPreparePreviewSelectionLayers`, `TSInstallPreviewPageHook`) |
| Test | `Tests/run-preview-window-chrome.py`, `Tests/run-experiment-themes.py`, `Tests/run-preview-scroller-knob.py` |

The pages themselves are inverted as PDFKit draws them, through the public
`-drawPage:toContext:`; that does not depend on this exception. The page views add
what that drawing does not reach: the white paper and the small picture of a page,
shown until its tiles are drawn, take the filters of a dark Preview, so a page does not
flash white while it is drawn after a scroll or a zoom; the layers of a selection and
of found text are inverted and screened over the page, so they show as on a light page
that was then inverted, instead of darkening a dark page further; and a page view
gets the light appearance as soon as PDFKit adds it, by a hook on `-didAddSubview:` of
the document view's class.

When it breaks: with pages shown dark, a page flashes white after a scroll or a
change of magnification, or a selected text and found text are dark and hard to see
on a dark page. The tests fail with "a page view has its paper layer", "a page view has
a selection effect layer" or "every page view is light as soon as it exists".

## AppKit's blur under the band in full screen

| | |
| --- | --- |
| Private part | `NSScrollPocket`, AppKit's blur under the band of the toolbar in a scroll view (macOS 26 and later) |
| Used by | The Preview of the single window in full screen (#74) |
| Code | `Sources/Preview/TSPreviewScrollerKeeper.m` (`TSScrollPockets`, `-placeBandGroundInScroll:band:`) |
| Test | `Tests/run-preview-scroll-pocket.py` |

In full screen AppKit gives this blur the height of the toolbar's own window, which is
taller than the part of it on the screen, so over the Preview of the single window
it hangs 16 points below the band, while the blur over the source ends with the band.
TeXShop hides a blur longer than the band in the single window and paints the band
in the window's color, as the band over the source looks. Outside full screen, and in
a Preview window of its own, the blur is left as it is.

When it breaks: in a full-screen single window, the blur under the toolbar is 16
points lower over the Preview than over the source. The test fails with "AppKit puts its
blur under the band (NSScrollPocket) into the scroll view of the Preview" when the class
has another name.

## The line of the toolbar at the divider of the single window

| | |
| --- | --- |
| Private part | `NSSeparatorToolbarItemView`, the view in which AppKit draws the line of a toolbar item that follows a divider (`NSTrackingSeparatorToolbarItem`) (macOS 26 and later), found by the name of its class in AppKit's frame view of the window (`window.contentView.superview`) and of the toolbar window in full screen |
| Used by | The toolbar of the single window, at the divider between the source and the Preview (#93) |
| Code | `Sources/Preview/TSPreviewScrollerKeeper.m` (`TSAlignToolbarSeparators`) |
| Test | `Tests/run-single-window-band-edge.py` |

AppKit parts the background of the band of the single window at the trailing edge of the
divider between the source and the Preview, and draws the line of the item that follows
the divider at its leading edge. With TeXShop's divider, wider than a point, the line and
the edge of the Preview's background were as far apart as the divider is wide. TeXShop
moves the view of that line to the trailing edge with a transform of its layer, and puts
it back when the divider is gone. No public interface places that line.

When it breaks: in the toolbar of the single window, a strip of the source's color shows
between the line at the divider and the background of the Preview. The test fails with
"AppKit draws the lines of the items that follow dividers in views of the class
NSSeparatorToolbarItemView" when the class has another name.

## The Spelling and Grammar panel

| | |
| --- | --- |
| Private part | The views inside the Spelling and Grammar panel: its table of suggestions, its language pop-up and its push buttons, found by walking its views |
| Used by | The replacement field and Change All that TeXShop adds below the panel |
| Code | `Sources/Editor/TSSpellSupport.m` (`+spellingSuggestionSelectionDidChange:`, `PanelControl`, `FitChangeAllRow`) |
| Test | `Tests/run-spell-change-all-row.py` (the row in the real panel, in each language); `Tests/run-spell-session.py` (the suggestion with a stand-in table) |

A suggestion chosen in the panel's list, with the mouse or the arrow keys, goes into
TeXShop's replacement field. The field is tied to the edges of the panel's language
pop-up and Change All to those of the panel's buttons, so the row lines up with the
panel in every language. If the table or the controls are not found, the field and the
button keep the sizes TeXShop gives them, and the replacement is typed.

When it breaks: clicking a suggestion leaves the replacement field as it was, or the
field and Change All do not line up with the controls above them. The row test fails
with the language and the edge that moved. The suggestion has no test with the real
panel; check it by hand (below).

## Unicode block names of the Character Viewer

| | |
| --- | --- |
| File | `/System/Library/Input Methods/CharacterPalette.app/Contents/Resources/UnicodeBlocks_Title.loctable` |
| Format | Binary property list: `{language: {block name: translated name}}` |
| Used by | Character Info (Edit menu): the block of a character, in the language of the interface |
| Code | `Sources/Panels/TSUnicodeBlockNames.m` (`TSLocalizedUnicodeBlockName`) |

The file is read once, when Character Info first shows a block. TeXShop takes the
names of its interface language (`pt` is `pt_BR`, `pt-PT` is `pt_PT`). The block of
a character comes from ICU (`libicucore`); its name is matched to the names of the
table by letters and digits, ignoring case, spaces and punctuation, with the
abbreviations of the table spelled out (`Ext.`, `Supp.`, `Desc.`, `Math`).

If the file is missing or cannot be read, or has no names for the language or for
a block, Character Info shows the English name of the block from Blocks.txt of
the Unicode Character Database. Nothing else depends on the file.

### Checking the file

For every new major version of macOS, including its betas, run

```sh
python3 Scripts/check-unicode-block-titles.py
```

on that version. It checks that the file is there and can be read, that it has
the twelve languages of TeXShop, that every name in it matches a block of ICU, and
that the name of a known block (Hiragana) is there in Japanese, and it lists the
blocks of ICU that the file does not name. It exits with a status other than 0 when
the file, a language, a match or the known name is missing. A copy of the file from
another Mac can be given as an argument. Then run

```sh
python3 Tests/run-glyph-popover.py
```

which shows Character Info in the twelve languages with the file of that Mac, and
checks that a missing, unreadable or changed file gives the English names. Add the
result to the table below.

Steps, in short:

1. The path: `/System/Library/Input Methods/CharacterPalette.app/Contents/Resources/UnicodeBlocks_Title.loctable` (check 1).
2. The number of languages read: twelve (check 2).
3. A known block: Hiragana in Japanese (check 5).
4. The tests: `Scripts/check-unicode-block-titles.py` and `Tests/run-glyph-popover.py`.

| macOS | Names in the file | Blocks of ICU without a name | Checked |
| --- | --- | --- | --- |
| 14.6.1 | 307 | 39 | 2026-11-15 |
| 15.6.1 | 334 | 12 | 2026-11-15 |
| 26.6.2 | 334 | 12 | 2026-11-15 |
| 27.2.1 | 335 | 11 | 2026-11-15 |

The blocks of ICU are those of the Mac the script runs on (Unicode 17.0 on 27.2.1);
the counts above were made against it.

### When the check fails

- The file moved or changed its format: find the new place or format (the
  Character Viewer is `CharacterPalette.app` in `/System/Library/Input Methods`),
  and change `TSCharacterViewerBlockTable` or `TSUnicodeBlockTranslations` in
  `Sources/Panels/TSUnicodeBlockNames.m`. Until then Character Info shows English
  names; it does not fail.
- A language is missing: Character Info shows English names in that language.
  Look for the language under another code and add it to `TableLanguage`.
- A name of the file matches no block of ICU: Apple spelled a block another way,
  for example with a new abbreviation. Add the abbreviation to `TSUnicodeBlockKey`
  and to `key()` in the script and in `Tests/run-glyph-popover.py`.
- A block of ICU has no name in the file: usually a block newer than the file. It is
  shown in English, which needs no change. If Unicode added blocks that TeXShop
  does not know by name, update the English names from Blocks.txt with
  `python3 Scripts/update-unicode-block-names.py Blocks.txt`.

`python3 Tests/run-glyph-popover.py --tables COPY...` checks Character Info with the
file of this Mac and with copies from other versions.

## The monospaced system font as the source font

| | |
| --- | --- |
| Font | `+[NSFont monospacedSystemFontOfSize:weight:]` (SF Mono; its names begin with a dot, such as `.AppleSystemUIFontMonospaced-Regular`) |
| Used by | The source font of new users (Settings > Editor > Document Font), and Restore Default next to it |
| Code | `Sources/Utilities/TSFontSupport.h` (`TSDefaultDocumentFont`, `TSUsableDocumentFont`, `TSIsSystemMonospacedFont`), `Sources/Utilities/NSText-Extras.m` |

The font itself comes from a public method. What is not documented is how it behaves as a font that the user keeps:

- The Font panel does not list it (`-[NSFontManager availableFonts]`), so it cannot be chosen there; Restore Default
  gives it back. TeXShop gives it to the source although the panel does not list it.
- The settings keep it with NSArchiver (`DocumentFont`), by its dotted name. TeXShop relies on NSArchiver bringing it
  back, also from settings written on an older macOS.
- While the Font panel is open for it, changing the size (from the list or typed) and making it bold send
  `changeFont:` and keep the font. TeXShop relies on that for the size of SF Mono.
- Its display name is not "SF Mono" (macOS 27 gives ".SF NS Mono Light"), so Settings shows "SF Mono" and the face
  name of the font descriptor.

When something fails, TeXShop does this; the settings are not changed:

- A saved font that does not come back (missing or damaged settings) gives the source the default font at 13 points.
- A saved font that comes back but cannot be used (neither listed by the Font panel nor SF Mono) gives the source
  the default font at the size that came back, kept to 1-288 points.
- A saved font that comes back at a size that is not finite gives the default font at 13 points.
- The default font is SF Mono. Only if AppKit gives no monospaced system font is it Menlo (or the user's fixed-pitch
  font, then the user font).
- If the Font panel no longer sends size changes for SF Mono, the source keeps its size, and the user can choose
  another font in the panel.

### Checking the font

For every new major version of macOS, including its betas, do all of the checks below on each macOS TeXShop supports
(now 14, 15 and 26, each in a virtual machine) and on the latest macOS on a Mac, and record each result in the table
at the end. First run

```sh
python3 Scripts/check-system-monospaced-font.py
```

It checks that AppKit gives the font in Regular and Semibold, fixed-pitch; that NSArchiver brings it back; that the
archive made on macOS 14 (`Tests/Fixtures/SystemMonospacedFont-macOS14.archive`) comes back as the Regular font of
that Mac at 12 points; that its name, `convertFont:toSize:` and `fontWithDescriptor:size:` keep it Regular at the size
asked for; that the bold trait gives a heavier face of it; and that it has a face name. On a Mac without Xcode, build
the probe with `--build PROBE`, run `PROBE FIXTURE > OUTPUT` there, and judge the output here with `--output OUTPUT`.
Then run

```sh
python3 Tests/run-default-source-font.py
```

(on a Mac with Xcode), start a copy of TeXShop with its own bundle identifier and no settings, and check that it
saved SF Mono at 13 points (the new user). Then check the Font panel by hand in that copy:

1. In Settings > Editor, the row shows "SF Mono Regular - 13" and Restore Default is dimmed.
2. Press Set... and choose Menlo 18 in the Font panel: the row shows "Menlo Regular - 18" and Restore Default can be
   pressed.
3. Press Restore Default with the Font panel open: the row shows "SF Mono Regular - 13", the button is dimmed, and
   the panel shows 13.
4. In the Font panel change the size from the list of sizes, then by typing a size and Return: each time the row
   shows SF Mono at the new size, and Restore Default can be pressed (it gives 13 again).
5. Make it bold in the Font panel (from macOS 26, Bold is in the menu of the panel's ≫ button): the row shows
   "SF Mono Semibold" (or the bold face of that version) and Restore Default can be pressed. The panels of macOS 14
   and 15 have no way to make this SF Mono bold, as they do not list the monospaced system font.

If the panel does not change the size (step 4), record it as failed: the source keeps its size.

| macOS | Script | New user gets SF Mono (12 points until 2026-12-12, 13 since) | Font panel by hand | Checked |
| --- | --- | --- | --- | --- |
| 14.6.1 | pass | yes | steps 1–4 pass (Helvetica in step 2); step 5 not possible | 2026-12-12 |
| 15.6.1 | pass | yes | steps 1–4 pass (Helvetica in step 2); step 5 not possible | 2026-12-12 |
| 26.7.3 | pass | yes | steps 1–5 pass (Helvetica in step 2) | 2026-12-12 |
| 27.2.1 | pass | yes | step 5 passes (Bold in the ≫ menu gives "SF Mono Semibold - 12"; Restore Default goes back to Regular); size list and typed size keep SF Mono (before Restore Default existed) | 2026-12-12 |

## SF Mono in the Font panel

| | |
| --- | --- |
| Private part | The location of the fonts of Terminal: `/System/Applications/Utilities/Terminal.app/Contents/Resources/Fonts/SF-Mono-*.otf` |
| Used by | The Font panel of the source font (Settings > Editor > Document Font) |
| Code | `Sources/Utilities/TSTerminalSFMono.h` (`TSRegisterTerminalSFMono`), called from `main()` in `Sources/App/main.m` |
| Test | `Tests/run-terminal-sf-mono.py` |

The monospaced system font that TeXShop gives the source by default is not listed by the Font panel. Terminal comes
with SF Mono as twelve ordinary fonts (macOS 14, 15, 26 and 27). When TeXShop starts, before it reads the saved source
font, it registers them for its own process only (`CTFontManagerRegisterFontURLs` with `kCTFontManagerScopeProcess`),
so that the Font panel lists SF Mono, and a source font saved as SF Mono from the panel can be used at the next start.
Nothing is copied or written: the registration ends when TeXShop quits. It is skipped when a font family named SF
Mono can already be used, such as one the user installed. Only `SF-Mono-*.otf` is registered, not the variable fonts
of the family SF Mono Terminal (`SFMono-Terminal.ttf`) that Terminal has from macOS 26.

When it breaks: SF Mono is missing from the Font panel. A source font saved as SF Mono from the panel cannot be used,
and the source gets the default font, at the size saved when it can be read, as for any saved font that cannot be
used; the settings are not changed.

## After each major update of macOS

For every new major version of macOS, including its betas, run on that version

```sh
python3 Tests/run-pinned-link-preview.py
python3 Tests/run-preview-window-chrome.py
python3 Tests/run-experiment-themes.py
python3 Tests/run-preview-scroller-knob.py
python3 Tests/run-preview-scroll-pocket.py
python3 Tests/run-spell-change-all-row.py
python3 Scripts/check-unicode-block-titles.py
python3 Tests/run-glyph-popover.py
python3 Scripts/check-system-monospaced-font.py
python3 Tests/run-default-source-font.py
python3 Tests/run-single-window-band-edge.py
python3 Tests/run-terminal-sf-mono.py
```

and look at TeXShop itself:

1. Tool tips of links: open a PDF with internal links (a document made with
   hyperref), turn on Link Popups, and rest the pointer on a link. Only TeXShop's
   popup shows; no yellow "Go to page" tool tip comes after it.
2. Dark Preview: choose Dark in the Appearance item of the Preview. Scroll quickly
   and change the magnification several times: the pages never flash white. Select
   text and search for a word: the selection and the found text are clearly visible
   on the dark page.
3. Blur under the band (macOS 26 and later): open a document in the single window
   and enter full screen. The blur under the toolbar ends at the same height over the
   Preview as over the source.
4. Spelling and Grammar panel: open Show Spelling and Grammar from a source window
   with a misspelled word. Click a suggestion in the panel: it goes into the
   replacement field below the panel. The field lines up with the language pop-up
   and Change All with the buttons above it.
5. Unicode block names: as described in
   [Unicode block names of the Character Viewer](#unicode-block-names-of-the-character-viewer).
6. SF Mono as the source font: the Font panel steps in
   [The monospaced system font as the source font](#the-monospaced-system-font-as-the-source-font).
7. Line of the toolbar at the divider (macOS 26 and later): open a document in the single
   window, as a window and in full screen, with the Preview on the right and then on the left.
   The line of the toolbar at the divider meets the background of the Preview, with no strip
   of the source's color between them.
8. SF Mono in the Font panel: on a Mac where SF Mono is not installed, press Set... in Settings > Editor. SF Mono is
   listed in All Fonts and in the fixed-width collection of the Font panel. Choose SF Mono Regular 14: the row shows
   "SF Mono Regular - 14" and the source shows it. Quit TeXShop and start it again: the row and the source still
   show SF Mono at 14 points. Restore Default gives the default SF Mono at 13 points.

When a check fails, TeXShop still works, with the behavior listed in the table at
the top. Fix the code named in that section, or, if no fix is found, note the macOS
version and what users see in the release notes.
