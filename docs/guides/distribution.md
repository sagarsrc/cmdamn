# GitHub distribution

Cmdamn uses GitHub Pages for its download page and GitHub Releases for versioned binaries. There is no paid service or Apple Developer account dependency for the unsigned preview.

## Artifacts

Run `scripts/build-release.sh v0.1.0-preview.2 --preview` on macOS with Swift 6.2+. The script creates a release-optimized universal binary, app icon, ad-hoc signature, ZIP and compressed DMG, then verifies the DMG and writes SHA-256 checksums. The DMG includes an Applications link and install instructions. Artifacts live in ignored `dist/release/<tag>/`.

The preview is not notarized and will not pass a normal Developer ID Gatekeeper assessment. Document the system's per-app Open Anyway process; do not advise disabling security or removing quarantine attributes. The terminal installer downloads versioned assets and checks their hash before copying. Checksums detect corruption; they are hosted beside the files and are not an independent publisher signature.

## Publishing

1. Update the default version in `scripts/install.sh`, website links, README links and release notes together.
2. Run the checks and `scripts/build-release.sh <tag> --preview`.
3. Inspect and mount the DMG read-only; verify the bundle signature and architecture slices. Do not install a second copy over a running development app.
4. Commit using `add:`, `fix:` or `docs:` subjects, push main, then push an annotated `vX.Y.Z-preview.N` tag.
5. The release workflow rebuilds and publishes DMG, ZIP, installer and checksums as a GitHub prerelease. The Pages workflow deploys `website/` from main. Versioned links work for prereleases; `/releases/latest/download/` excludes them, so do not use it for preview assets.
6. Verify the public site and a downloaded binary's checksum before sharing.

The initial release may be uploaded from the locally verified build instead of retriggering the tag workflow. Do not overwrite an existing public release's assets; issue a new preview tag.

## Future Apple signing (optional)

`CMDAMN_SIGN_IDENTITY='Developer ID Application: …'` enables hardened runtime and secure timestamping. `CMDAMN_NOTARY_PROFILE=<keychain-profile>` submits the app ZIP to Apple's notary service, staples the application, then creates, signs, notarizes and staples the DMG. Store credentials in Keychain using Apple's documented notarytool workflow. These settings are optional; never commit private keys or credentials.

## Public source hygiene

Publish application source, license, packaging, scripts, workflows, website and public guides. Keep private experiment notes, local user window titles and conversation handoffs out of public Git history. The initial public branch is exported independently from local development history for this reason.
