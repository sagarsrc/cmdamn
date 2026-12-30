<p align="center"><img src="Packaging/Cmdamn.png" width="112" alt="Cmdamn logo"></p>

# Cmdamn

I was tired of Cmd-Tab taking me to an app when I wanted a specific window.
Too many browser windows. Too much cycling. Enough.
So I built the switcher I wanted—and made it free for everyone.

**A native macOS window switcher with virtual workspaces, keyword and fuzzy search, and keyboard-first organization.**

[Download for Mac](https://sagarsrc.github.io/cmdamn/) · [Releases](https://github.com/sagarsrc/cmdamn/releases) · [Report a bug](https://github.com/sagarsrc/cmdamn/issues)

## Install

Requires **macOS 14+**. One universal download supports **Apple Silicon and Intel**.

1. Download the [v0.1.0-preview.10 DMG](https://github.com/sagarsrc/cmdamn/releases/download/v0.1.0-preview.10/Cmdamn-v0.1.0-preview.10-universal.dmg).
2. Open it, drag **Cmdamn** to **Applications**, and eject the disk image.
3. Open Cmdamn and allow **Accessibility** access during setup.
4. Press **Option-Space** to organize your windows.

**This is an early preview, not Apple-notarized or Developer ID signed.** If macOS blocks it, first attempt to open the app, then use **System Settings → Privacy & Security → Open Anyway** if you trust it. Keep macOS security protections enabled. [Apple’s instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac).

Every release includes `SHA256SUMS`. To verify a download, put it beside that file and run `shasum -a 256 -c SHA256SUMS --ignore-missing` (or compare `shasum -a 256 <file>` with its matching line).

### Terminal installation

Download the installer, inspect it, then run it:

```sh
curl -fL https://github.com/sagarsrc/cmdamn/releases/download/v0.1.0-preview.10/install.sh -o /tmp/cmdamn-install.sh
less /tmp/cmdamn-install.sh
sh /tmp/cmdamn-install.sh
```

It downloads the versioned ZIP, checks its SHA-256, verifies the app’s local code signature, and installs into `~/Applications` without sudo. It retains a backup when updating. Set `CMDAMN_INSTALL_DIR=/Applications` for another destination you can write to. Quit Cmdamn before updating. This installer does not remove quarantine attributes or bypass Gatekeeper.

## What it does

- **Switch individual windows.** Command-Tab opens one compact window and workspace switcher. Keep Command held: Tab or Shift-Tab cycles windows, Left/Right previews workspaces, Up/Down selects a window, and typing searches app names and titles. Release Command to open the selection; Escape cancels.
- **Organize windows into workspaces.** Split one app’s windows across Work, Personal or any groups you name. Use the live overview to drag windows or move them by number.
- **Search across workspaces.** Matches outside the current workspace appear in a separate section. Opening one keeps its assignment.
- **Save layouts.** Save named snapshots of groups and assignments, then restore them after confirmation. Command-S updates your quick-save layout with visible feedback.
- **Use native controls.** Inline workspace rename, gear settings, recorded keyboard shortcuts, and System/Light/Dark appearance.
- **Keep configuration portable.** Export and import workspaces, layouts, shortcuts and appearance as validated JSON.
- **Remember a Code project.** Optionally attach a local or SSH VS Code folder to a workspace; opening it does not assign every Code window.

Workspaces are independent of macOS Spaces. Cmdamn groups existing windows; it does not replace Mission Control, move native desktops or launch a full saved session.

Command-Tab keeps the active virtual workspace’s windows together across native desktops and monitors. A fixed-width location column shows the desktop number when available and identifies external displays by name.

## Default shortcuts

| Shortcut | Action |
|---|---|
| `cmd` + `Tab` | Open the unified switcher; Tab cycles windows; Shift reverses |
| Release `cmd` | Focus the selected window |
| Type while cycling | Search windows |
| `cmd` + `,` while cycling | Open Settings |
| `Option` + `Space` | Open the Windows overview |
| Hold `Command`, then `←` / `→` after opening the switcher | Preview the previous / next workspace |
| Right `cmd` + `1–9` / `0` | Switch workspace / Uncategorized |
| Double-tap Right `cmd`, release, then `1–9` / `0` | Move the focused window to a workspace / Uncategorized |
| `cmd` + backtick | Cycle the current app’s windows |

Tap Right Command twice quickly, release it, then press a number within 1.5 seconds. Escape, another key, or a mouse click cancels. You can also record this gesture by double-tapping Right Command in Shortcuts.

Moving a focused window shows “Moved [app name] to [workspace name]” with the destination workspace highlighted, briefly and without taking keyboard focus.

Inside the overview: **↑/↓** select, **Tab** changes pane, **1–9** move the selected window, **0** unassigns, **cmd-Z** undoes the last move, **cmd-S** saves a layout, **Return** opens, and **Esc** closes. The previously focused window is selected when you open it. Numbers stay text while editing a name or searching.

Click a workspace name to rename it; Return saves and Escape cancels. Its gear opens project/app-rule settings. Saved layouts, General and Shortcuts are in the sidebar. Appearance and reset/recovery live in General. Record shortcut changes in Shortcuts; Escape cancels recording.

## Permissions and privacy

Accessibility access allows Cmdamn to discover window titles, focus windows and intercept its switching shortcuts. The app uses public AppKit, Core Graphics and Accessibility APIs. Configuration is stored locally in macOS preferences. The app has no telemetry or cloud account requirement. Window titles are used locally for display, matching and saved window identities.

Permissions are requested from explicit setup actions. Updating an unsigned preview may require re-enabling Accessibility access. Cmdamn runs in the menu bar; use its menu to quit. To uninstall, quit it and move the app to Trash. Preferences remain unless removed separately.

## Build from source

Requires a macOS Swift toolchain with **Swift 6.2+** and the macOS SDK.

```sh
git clone https://github.com/sagarsrc/cmdamn.git
cd cmdamn
swift build --product cmdamn
swift run cmdamn-core-check
swift run cmdamn workspace self-check
./scripts/build-local-app.sh
open dist/Cmdamn.app
```

For local development, `./scripts/dev-install.sh` rebuilds and launches one copy. See [development and testing](docs/guides/development-testing.md).

## Build a release

Commit your source changes on `main`, then publish the next preview and install it locally:

```sh
./scripts/release.sh --install
```

The script picks the next preview version, runs checks, builds and verifies the universal DMG, updates download links and release notes, commits the version updates, pushes the tag, waits for GitHub, and verifies the public downloads. Use `--dry-run` to preview the steps or `--resume <tag>` to finish verification after an interruption. It uses your saved GitHub credentials without changing the active account.

To build download files locally without publishing:

```sh
./scripts/build-release.sh v0.1.0-preview.10 --preview
```

Creates a universal `.app`, `.dmg`, `.zip`, installer and `SHA256SUMS` under `dist/release/<version>/`. The DMG contains an Applications shortcut, installation instructions and the license. Version tags trigger the GitHub release workflow; pushes to main deploy the download page.

Optional future signing uses `CMDAMN_SIGN_IDENTITY` and a preconfigured `CMDAMN_NOTARY_PROFILE`; no signing credentials are stored in the repository. See [distribution](docs/guides/distribution.md).

## Contribute

Bug reports should include macOS version, CPU architecture, app version, reproduction steps and whether Accessibility is enabled. Redact private window titles from screenshots. Small, focused pull requests are welcome. Use commit subjects such as `add: workspace feature`, `fix: focus regression` or `docs: installation steps`.

This preview has been exercised locally on Apple Silicon. The Intel slice is built into the universal binary; Intel hardware validation and broader app compatibility testing are still welcome. No automatic updater is included yet; download a newer release and replace the app after quitting.

## License

[Apache License 2.0](LICENSE). Copyright 2026 Sagar Sarkale.
