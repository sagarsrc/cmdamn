# GitHub distribution

Cmdamn uses GitHub Pages for its download page and GitHub Releases for versioned binaries. There is no paid service or Apple Developer account dependency for the unsigned preview.

## Artifacts

Run `scripts/build-release.sh v0.1.0-preview.10 --preview` on macOS with Swift 6.2+. The script creates a release-optimized universal binary, app icon, ad-hoc signature, ZIP and compressed DMG, then verifies the DMG and writes SHA-256 checksums. The DMG includes an Applications link and install instructions. Artifacts live in ignored `dist/release/<tag>/`.

The preview is not notarized and will not pass a normal Developer ID Gatekeeper assessment. Document the system's per-app Open Anyway process; do not advise disabling security or removing quarantine attributes. The terminal installer downloads versioned assets and checks their hash before copying. Checksums detect corruption; they are hosted beside the files and are not an independent publisher signature.

## Publishing

Commit source changes on `main`, then run:

```sh
./scripts/release.sh --dry-run
./scripts/release.sh --install
```

The first command is an offline preview. The second picks the next preview number, checks GitHub write access and remote history, updates version links, runs the core/app checks, builds a universal preview, mounts its DMG read-only, checks signing/architectures/checksums, and reinstalls the local app. It then commits only the release version files, pushes `main` and an annotated tag, waits for the release and Pages workflows, and downloads the public assets to check their hashes and the download page. Omit `--install` to leave the running app alone; provide an explicit preview tag as the first argument when needed.

The script requires a clean working tree and never overwrites an existing tag or release. It generates notes from commit subjects unless `RELEASE_NOTES.md` already contains a `## New in <new tag>` section. To supply curated notes, commit that section with your source changes before publishing. If interrupted after the tag is pushed, run `./scripts/release.sh --resume <tag>` to wait and verify without rebuilding or retagging.

Credentials are scoped to the script process. It uses an existing `GH_TOKEN`, or the repository owner's saved `gh` account when available; `CMDAMN_GH_ACCOUNT` selects another saved account. The active account and stored Git credential helpers are unchanged. `CMDAMN_DOWNLOAD_PAGE` can override the GitHub Pages URL for a custom domain.

The tag workflow rebuilds and publishes DMG, ZIP, installer and checksums as a GitHub prerelease. Pages deploys `website/` from `main`. Versioned links work for prereleases; `/releases/latest/download/` excludes them, so do not use it for preview assets.

The initial release may be uploaded from the locally verified build instead of retriggering the tag workflow. Do not overwrite an existing public release's assets; issue a new preview tag.

## Future Apple signing (optional)

`CMDAMN_SIGN_IDENTITY='Developer ID Application: …'` enables hardened runtime and secure timestamping. `CMDAMN_NOTARY_PROFILE=<keychain-profile>` submits the app ZIP to Apple's notary service, staples the application, then creates, signs, notarizes and staples the DMG. Store credentials in Keychain using Apple's documented notarytool workflow. These settings are optional; never commit private keys or credentials.

## Public source hygiene

Publish application source, license, packaging, scripts, workflows, website and public guides. Keep private experiment notes, local user window titles and conversation handoffs out of public Git history. The initial public branch is exported independently from local development history for this reason.
