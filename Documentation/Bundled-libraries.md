# Bundled libraries

Checked against upstream on December 24, 2026. The entries below describe the
libraries actually linked by the TeXShop target, not every historical copy kept
in `3rdparty/`.

| Component | Version | Used files | Upstream |
| --- | --- | --- | --- |
| Sparkle | 2.11.1 (2070) | `Frameworks/Sparkle.framework` | [2.11.1](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1) |
| OgreKit | 2.1.12 | `Frameworks/OgreKit.framework` | [2.1.12](https://github.com/sonoisa/OgreKit/tree/2.1.12) |
| Onigmo | 6.2.0 | Embedded in OgreKit | [6.2.0](https://github.com/k-takata/Onigmo/releases/tag/Onigmo-6.2.0) |
| zlib | 1.4 | `3rdparty/zlib/libz.a` | [1.4](https://github.com/madler/zlib/releases/tag/v1.4) |
| SyncTeX parser | 1.21 (TeX Live, December 6, 2026) | `Sources/ThirdParty/SyncTeX/synctex_parser*`, `Sources/ThirdParty/SyncTeX/synctex_version.h` | [TeX Live sources](https://github.com/TeX-Live/texlive-source/tree/a5956c9393fd7599d47ec35c5b475d6a892989ec/texk/web2c/synctexdir) |

## Before each release

Before every release, including betas and release candidates, compare each
component with its upstream and record the date of the check above.

| Component | Where to look | Rule |
| --- | --- | --- |
| Sparkle | [Releases](https://github.com/sparkle-project/Sparkle/releases) | Adopt the newest non-prerelease version. Check its notes for changes to the appcast, the signing tools or `Info.plist` keys, and update the tool version and checksum in `Sparkle-updates.md`. |
| zlib | [Releases](https://github.com/madler/zlib/releases) | Adopt the newest release with `Scripts/build-zlib.py`. |
| SyncTeX parser | [TeX Live `texk/web2c/synctexdir`](https://github.com/TeX-Live/texlive-source/commits/trunk/texk/web2c/synctexdir) | Follow TeX Live, not the author's repository. Copy changed files and update `SyncTeX-source.json`. |
| OgreKit, Onigmo | [OgreKit](https://github.com/sonoisa/OgreKit/commits), [Onigmo](https://github.com/k-takata/Onigmo/releases) | Check for new commits or releases. |
| `latexmk` and other bundled scripts | [CTAN](https://ctan.org/pkg/latexmk) | Adopt the version in the newest TeX Live or CTAN. |

Mention each update in the release notes, under Bundled tools.

## zlib

See `3rdparty/zlib/README.md` for the source archive URL, checksum and rebuild
command. Both target configurations explicitly use the matching vendored headers.
`Scripts/build-zlib.py` builds and tests arm64 and x86_64 before replacing the
static archives. Upstream source is preserved without edits.

## SyncTeX

The parser and utility source files are copied without edits from TeX Live commit
`a5956c9393fd7599d47ec35c5b475d6a892989ec`. Their individual checksums are recorded
in `Documentation/SyncTeX-source.json`. The upstream readme and license notices
are retained in `Sources/ThirdParty/SyncTeX/synctex_parser_readme.md` and the source headers.
TeXShop uses the standalone configuration, without `SYNCTEX_USE_LOCAL_HEADER`;
TeX Live's engine-specific `synctex_parser_local.h` is not required.

TeX Live's `synctex_parser_version.txt` reads 1.32 from December 6, 2026, while
`synctex_version.h` still reports 1.21. The parser is the same 1.21 code with
TeX Live's later fixes; it is not the refactored 1.31 of the author's repository.

The earlier local correction for magnifications below 1000 is present in upstream
1.21 (floating-point division by `1000.0`). The old parser in
`synctex_parser_old.c/.h` remains available for documents requesting
`% !TEX useOldSyncParser`. It shares the updated utility code and zlib.
The historical command-line SyncTeX executables are separate from this parser
update and are not replaced.

Run `python3 Tests/run-synctex-parser.py` to check forward and inverse queries
using LuaLaTeX and pdfTeX, compressed and uncompressed data, Unicode/space-containing
paths, reduced magnification, and missing/invalid input. It runs the current and
legacy parsers on both architectures. Set `TEXLIVE_BIN` if TeX Live is installed
elsewhere. Intel execution on Apple Silicon requires Rosetta.

## Unicode block names

Character Info shows the Unicode block of a character. The block comes from ICU
(`unicode/uchar.h` of the macOS SDK, linked as `libicucore`), which also gives the
name, general category and version. The English names in
`Sources/Panels/TSUnicodeBlockNames.m` are those of Blocks.txt in the Unicode
Character Database; `Scripts/update-unicode-block-names.py` writes them from a
Blocks.txt. The names in other languages are read at run time from the table of the
Character Viewer of macOS
(`/System/Library/Input Methods/CharacterPalette.app/Contents/Resources/UnicodeBlocks_Title.loctable`);
where it is missing, or has no name for the language or the block, the English name
is shown. That file has to be checked after each major update of macOS; see
[Parts of macOS that are not public](macOS-resources.md#unicode-block-names-of-the-character-viewer).

## OgreKit and Sparkle

Do not infer OgreKit's recency from the largest version number: upstream tag
`3.0.2` points to `7f7ab1e452336fb73f23fcc57451e61919f87b3d` (2018), whereas
`2.1.12` points to `6bcba98650d3099bec84fa33443e6e0d8856a1bd` (2022).
The upstream README currently offers 2.1.12. The bundled framework
(`Frameworks/OgreKit.framework`) reports 2.1.12 and its Onigmo headers report
6.2.0.

The Sparkle framework in `Frameworks/` is the one linked and embedded by the target.

Apple frameworks such as PDFKit, AppKit and WebKit are provided by macOS. The
Spotlight importer and adapted NoodleKit source are maintained as part of this
project rather than replaced with a third-party binary during library updates.
