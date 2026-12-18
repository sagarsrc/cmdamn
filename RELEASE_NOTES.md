A free, native macOS window switcher for people who want a window, not another lap around their apps.

## New in v0.1.0-preview.8

- Search now matches multiple keywords across app names and window titles in any order, with partial-word matching and fuzzy abbreviations.
- Added tolerance for common typing mistakes, including swapped, missing, extra, and wrong letters while typing.
- Direct keyword matches take priority over fuzzy results. The best direct match in another workspace is selected when the current workspace has only fuzzy matches; local matches retain priority at the same match level.
- Kept the existing Other workspaces separator and added regression checks for keyword ranking, typo recovery, and cross-workspace selection.

## New in v0.1.0-preview.7

- Fixed removed windows being automatically assigned back after temporary window-discovery gaps. Automatic adoption now remembers previously seen windows and respects explicit removals and app-rule exclusions.
- Fixed fast double-tap Right Command moves switching workspaces when the number overlaps the second tap. Both released and overlapping number input now move the focused window.
- Added regression checks for removal, refreshed previews, discovery gaps, and overlapping move-shortcut input.

## New in v0.1.0-preview.6

- Improved Option-Space keyboard navigation: Up/Down continues between panes, and Option-Up/Down jumps between workspace groups, including empty workspaces, while keeping the selection visible. Browsing does not activate a workspace.
- Replaced the wide workspace rename focus ring with a compact field and thin outline. Long names truncate and remain available in tooltips.
- Added regression checks for pane boundaries, empty workspace navigation, and selection retention during refresh.

## New in v0.1.0-preview.5

- Fixed Command-Tab staying in the previous workspace after moving the focused window with double-tap Right Command and a number. With focus following enabled, moving to 0 immediately scopes the switcher to Uncategorized; moving to a named workspace follows that destination.
- Added regression checks for unchanged focus, refreshed switcher membership, automatic app-rule exclusions, persistence, and disabled focus following.

## New in v0.1.0-preview.4

- One Command-Tab switcher for windows and workspaces: Tab/Shift-Tab cycles windows, Left/Right previews workspaces, Up/Down selects a window, and typing searches. Release Command to open; Escape cancels. The old default Option-Tab binding is disabled, with custom shortcuts preserved.
- A compact, fixed-size panel keeps workspace tabs and the footer anchored across sparse, empty and filtered workspaces. Long VS Code paths truncate within the panel and remain available in tooltips.
- Faster workspace browsing with cached membership, previews, rows, icons and tabs. Desktop/monitor metadata is cached and deferred past quick taps.
- Window activation and focus reads no longer wait behind discovery. Workspace activation raises its windows as one batch and activates the preferred application once.
- Fixed rapid Command-Tab release races and stale recency updates. Focus notifications update ordering sooner; older discovery results cannot overwrite a newer activation.
- One-command releases: `./scripts/release.sh --install` builds, checks, installs, publishes and verifies the next preview. Includes offline dry runs and resumable release verification.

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
