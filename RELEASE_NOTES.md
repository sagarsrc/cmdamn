A free, native macOS window switcher for people who want a window, not another lap around their apps.

## New in v0.1.0-preview.3

- Clearer move confirmations: “Moved [app] to [workspace]”, with a highlighted workspace badge, aligned columns and more breathing room.
- Double-tap Right Command, release, then press a number to move the focused window to a workspace.
- Better window discovery across native desktops, with aligned desktop and monitor details in the switcher.
- Preserve workspace membership when sibling windows close; automatically adopt newly opened windows into the active workspace.
- Updated download-page walkthrough.

## Install

- **macOS 14+, Apple Silicon and Intel:** download the universal DMG, open it and drag Cmdamn into Applications.
- Open the app, allow Accessibility access during setup, then press **Option-Space**.
- Terminal users can download and inspect `install.sh`, then run it. It verifies the ZIP checksum and installs in `~/Applications`.
- `SHA256SUMS` covers the DMG, ZIP and installer.

## Preview status

This build is locally ad-hoc signed, **not Developer ID signed or Apple-notarized**. macOS may block the first launch. After attempting to open the app, use **System Settings → Privacy & Security → Open Anyway** if you trust the download. Do not disable Gatekeeper. An update may require renewing Accessibility access.

The universal binary contains both architectures. Local UI testing was on Apple Silicon; Intel hardware feedback is welcome. No automatic updater yet: quit Cmdamn, then replace the application with the next release.

## Included

- Command-Tab window switching and fuzzy search.
- Virtual workspaces with keyboard moves, drag-and-drop, inline rename and gear settings.
- Named layout snapshots, visible save feedback and move undo.
- Recorded shortcuts; System, Light and Dark themes.
- Local preferences with validated JSON import/export.
- Optional local/SSH VS Code project launch metadata.
- Aligned Command-Tab footer with separate search, settings and close hints.

Workspaces do not replace native macOS Spaces or restore full application sessions. Apache-2.0 licensed. Bug reports and focused pull requests are welcome.

[Download page](https://sagarsrc.github.io/cmdamn/) · [Source](https://github.com/sagarsrc/cmdamn) · [Issues](https://github.com/sagarsrc/cmdamn/issues)

The terminal installer uses HTTP/1.1 with bounded connection/download timeouts and retries for macOS curl compatibility.
