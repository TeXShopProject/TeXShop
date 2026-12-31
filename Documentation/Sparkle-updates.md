# TeXShopProject updates

TeXShop uses Sparkle 2.11.2, with the framework kept in `Frameworks/Sparkle.framework`. TeXShop 5.59 through 6.01 RC4 shipped Sparkle 2.10.1, 6.01 RC5 shipped 2.11.0, and 6.01 through 6.02 beta 5 shipped 2.11.1.

The feed is https://texshop.app/appcast.xml. It is part of the website deployed from `website/` by the manual **Publish website** GitHub Actions workflow. Edit website sources in this repository, commit and push after review, then run that workflow. GitHub Pages must be configured to use GitHub Actions. Site URL: https://texshop.app/.

The feed contains releases and, on the `prerelease` channel, the newest beta. A cached legacy feed URL is overridden by the updater delegate so the installed application's feed remains authoritative.

## Prereleases

Settings › Updates › “Update to prereleases when available” lets the updater see items marked `<sparkle:channel>prerelease</sparkle:channel>` (`allowedChannelsForUpdater:` in `TSSparkleController.m`). It applies to automatic and manual checks alike. It is off by default; the first launch of each beta build (a build version with a letter, such as `5.60b11`) turns it on, and the user may turn it off again for that beta. Every application that reads this feed uses Sparkle 2, so items on a channel are invisible to applications that have not opted in. Sparkle orders `5.59 < 5.60b10 < 5.60b11 < 5.60 < 5.60.1`, so a beta tester receives the release, and turning the switch off never downgrades.

Prepare a beta with `--prerelease NOTES.md`, where the notes are the Markdown body of its GitHub release. The application must have a short version such as `5.60 beta-11` and the build version `5.60b11`; the archive is `TeXShop-5.60-beta-11.zip` under the tag `v.5.60-beta.11`, and the item links to that GitHub release. The newest beta replaces the previous one in the feed, and a release removes the betas of its own version. The first beta that contains the setting has to be installed by hand; later betas reach it automatically.

## Signing

The new EdDSA public key is embedded in `Resources/Info.plist`. Its private key is stored in the maintainer's login Keychain under account `TeXShopProject`; an owner-only backup is kept outside the repository. Never commit or upload that backup. No signing private key is required for website deployment.

Use the official Sparkle 2.11.2 tools from https://github.com/sparkle-project/Sparkle/releases/tag/2.11.2. The release archive `Sparkle-2.11.2.tar.xz` has SHA-256 `5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528`.

## Prepare a release

Before every release, including betas and release candidates, check the bundled libraries against upstream as described in [Bundled libraries](Bundled-libraries.md#before-each-release), and update any that have a newer release before building.

Before every final release, bring the bundled documents to its version; none of them changes by itself:

- **Manual:** the version on the title page and in the first sentence of the preface of `DocumentSources/Manual Source/Manual.tex`. Typeset it with XeLaTeX (three times) and copy `Manual.pdf` beside the source and to `Resources/Interfaces/Base.lproj`.
- **Changes and About This Release:** put the version first in the default `--versions` of `Scripts/build-release-documents.py`, add a “Changes in” section to `About This Release.tex` and change the version in its title, then run the script.
- **What’s new in the English help:** add the version to `Resources/Interfaces/en.lproj/TeXShopHelp/pgs/whatisnew.htm` and run `Scripts/build-help-indexes.sh en`.

`Tests/test-release-documents.py` fails while the version written in one of these sources is behind the newest release notes. It does not check that the PDF files and the indexes were rebuilt.

The index keeps at most 2000 words of the What’s new page: list only the main changes there, and check it with `Tests/check-whatsnew-index-terms.py`.

1. Build the universal Release application. Run `python3 Scripts/sign-release.py /path/to/TeXShop.app --identity "Developer ID Application: Your Name (TEAMID)"` to sign nested code inside out with secure timestamps, preserving required entitlements but removing `get-task-allow`. Then notarize the ZIP with `xcrun notarytool submit /path/to/TeXShop.zip --keychain-profile TeXShop --wait` and staple the ticket with `xcrun stapler staple /path/to/TeXShop.app`. Check the release on supported macOS versions.
2. Run `python3 Scripts/prepare-sparkle-release.py /path/to/TeXShop.app /path/to/new-staging-directory --tools /path/to/Sparkle/bin`. The script checks the application's feed, public key, code signature, Gatekeeper assessment and stapled ticket, creates the ZIP, signs and verifies it, and prepares a signed appcast preserving earlier items. It never uploads anything.
3. Review the archive, release notes and appcast. After publication approval, create the matching GitHub release tag (`v.5.59` for 5.59) and upload `TeXShop-5.59.zip` unchanged.
4. After confirming the public archive is available, replace `website/appcast.xml` with the staged signed appcast, commit/push after review, and deploy the website. Do not edit an appcast after signing it; re-sign it after every edit.
5. Test the public feed from an earlier TeXShopProject-signed release before announcing automatic updates. The first release establishes that update path.

Koch's existing releases use his feed and keys. This new key does not authorize updates for them. A transition through his feed requires coordination with Koch; otherwise users install 5.59 manually and receive subsequent updates from TeXShopProject.

For the 5.59 domain transition, use `--replace-existing` to replace the existing 5.59 item in the staged feed. This option requires exactly one matching release and build version, preserves other releases, and still signs and verifies the complete feed. With the unchanged build number, an already-installed 5.59 must be replaced manually. Publish the replacement archive and verify its public checksum before deploying the replacement feed.

## Localized release notes

Starting with 6.00, prepare both `Documentation/Releases/<version>.md` (English)
and `<version>-ja.md` (Japanese). Each must start with `# TeXShop <version>`.
While the release is being prepared, retain `<!-- release-status: draft -->` in
each file. Finalize the content and remove that marker before packaging; the
preparation script rejects drafts or missing notes before invoking signing tools.
Keep the matching articles in `website/release-notes.html` and
`website/release-notes-ja.html` consistent with these documents.

`prepare-sparkle-release.py` embeds both documents as localized Markdown
`description` elements in the new appcast item. Sparkle selects the appropriate
language (English is the fallback) and displays the changes in its update window.
TeXShop 5.59 already ships Sparkle 2.10.1, which supports this format. The notes
are covered by the whole-appcast signature, so they do not require separately
signed HTML files. The existing signed `website/appcast.xml` is unchanged until
an actual release is prepared. The full release-history link also lets Sparkle
open the website's release notes.

Before publication, verify the update window in isolated English and Japanese
5.59 installations using the finalized signed feed. Check both the note display
and the update itself. Do not modify the signed appcast after signing it.

Reference: https://sparkle-project.org/documentation/publishing/
