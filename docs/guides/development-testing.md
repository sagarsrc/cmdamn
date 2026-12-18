# Cmdamn development testing guide

Run commands from `/path/to/cmdamn`. Cmdamn targets macOS 14 or newer and uses standalone executable checks that work with Swift Command Line Tools.

## Current interaction model

Option-Space opens the main window hub. It shows live windows only: Uncategorized on the left, named workspaces on the right. Settings is embedded in this same panel. Escape returns from Settings to windows, then closes the hub.

| Default shortcut | Result |
|---|---|
| Command-Tab | One switcher: Tab/Shift-Tab cycles windows; Left/Right previews workspaces; Up/Down selects a window; type to search; release Command opens the selection |
| Option-Tab | Disabled by default; workspace navigation is included in Command-Tab |
| Right Command-1…9 / 0 | Switch directly to a named workspace / Uncategorized |
| Double-tap Right Command, release, then 1…9 / 0 | Move the focused window to a named workspace / Uncategorized |
| Option-Space | Open the window hub |

Standalone search and a separate Uncategorized-window cycle are optional commands, disabled by default. Settings → Shortcuts uses grouped shortcut recorder capsules with inline clear buttons and Restore Defaults. Existing custom bindings can differ from defaults; inspect the installed settings before testing.

Within the hub, Up/Down selects a window, continuing between panes at their shared boundary. Tab or Left/Right changes sides. Option-Up/Down jumps between workspace groups, including empty workspaces, and scrolls the selection into view without activating a workspace. Return opens the selected window. When selecting rows, pressing **1–9 moves the selected window immediately** to that workspace; **0 unassigns it**. Selection advances within the source list. Command-Z undoes the last move, and Command-S saves the layout. There is no destination-picker step or per-row Move menu. Search text remains text while the search field has focus; use Down or Tab to resume row selection.

## What verification proves

| Layer | Command or method | Coverage |
|---|---|---|
| Compile | `swift build --product cmdamn` | Swift compilation and linking |
| Core behavior | `swift run cmdamn-core-check` | Keyword search, selection, ordering, cycling, and cross-workspace results |
| App/model checks | `.build/debug/cmdamn workspace self-check` | Isolated persistence, ownership, shortcuts/routing, hub selection, layouts/reset, JSON configuration, focus following, and Code launch arguments |
| Patch hygiene | `git diff --check` | Whitespace errors in tracked changes |
| Development install | `./scripts/dev-install.sh` | Bundle construction, stable signing requirement, signature verification, and one running process |
| Native UI inspection | Computer-use/native app tools | Visible controls, keyboard navigation, drag/drop, panel transitions, and observed window behavior |
| Physical acceptance | Human keyboard and pointer input | Actual device modifiers, timing, layouts, and held-key gestures |

Deterministic shortcut-routing checks do not prove delivery through the installed global event tap. Generated input does not prove physical right/left Command behavior or human timing. Record these evidence layers separately.

## Inspect, build, and install

Read status before changing anything:

```sh
git status --short
rg -n "relevantSymbol|relevantShortcut" Sources README.md docs
dist/Cmdamn.app/Contents/MacOS/Cmdamn workspace list
```

Preserve unrelated edits. CLI create, add/remove-app, and switch commands mutate user configuration; listing is read-only.

Run the required checks:

```sh
swift build --product cmdamn
swift run cmdamn-core-check
.build/debug/cmdamn workspace self-check
git diff --check
```

The app/model checks use isolated temporary UserDefaults suites. Add state assertions there; add framework-independent search/selection checks in `Sources/CmdamnCoreChecks`. Never run destructive model tests against the user's normal suite.

When the managed environment denies the default compiler cache or nested sandbox, use the writable cache and SwiftPM sandbox override:

```sh
CLANG_MODULE_CACHE_PATH=/private/tmp/cmdamn-clang-cache swift build --disable-sandbox --product cmdamn
CLANG_MODULE_CACHE_PATH=/private/tmp/cmdamn-clang-cache swift run --disable-sandbox cmdamn-core-check
```

Known missing Command Line Tools search-path warnings are acceptable only with exit status zero. A precondition failure, missing executable, or nonzero exit is a failure.

Install for native acceptance:

```sh
./scripts/dev-install.sh
codesign --verify --deep --strict dist/Cmdamn.app
codesign -d -r- dist/Cmdamn.app
pgrep -x Cmdamn
```

The installer stops old exact-name Cmdamn processes, rebuilds the bundle, verifies its signature, and launches exactly one instance. The designated requirement must be `identifier "com.sagarsarkale.cmdamn"`. Do not alternate between `swift run cmdamn` and the signed installed bundle for permission acceptance.

## Permissions and state

If window discovery or global shortcuts fail, use Setup & Permissions → Check again, confirm the installed bundle is running, and inspect its macOS privacy approval. Remove/re-add the entry only after a signing-identity change; normal development installs retain the stable identity. Cmdamn does not request Screen Recording access.

Read persisted scope when diagnosing a mismatch:

```sh
dist/Cmdamn.app/Contents/MacOS/Cmdamn workspace list
defaults read com.sagarsarkale.cmdamn activeWorkspace
defaults read com.sagarsarkale.cmdamn activeUncategorized
```

A starred named workspace is active. No named star with `activeUncategorized = 1` means Uncategorized. Workspace numbers follow saved order. Workspace tabs follow saved order, including Uncategorized; activation history does not reorder them.

## Native shortcut acceptance

Use purpose-built native computer-use tools for app interactions and screenshots. Use developer tools for builds and isolated model checks. Do not substitute AppleScript/System Events, raw input-injection scripts, or shell-driven UI automation for native inspection.

Check the installed bundle:

- Held Command-Tab, repeated Tab, reverse cycling, release, Escape, and immediate typing.
- Hold Command-Tab, then use Left/Right to preview named workspaces and Uncategorized in saved order without activating windows. Tab/Shift-Tab and Up/Down select windows; typing searches apps and titles, retaining cross-workspace recovery results. Release Command or press Return to open the selected window exactly once. Escape or an outside click cancels. Empty workspaces can be selected with an empty query; a no-match search must not activate an unrelated window. Long VS Code paths must truncate inside the display bounds. The old default Option-Tab is disabled once on upgrade; custom shortcuts and later explicit edits survive.
- Physical Right Command-number switches; Left Command-number reaches the foreground app with defaults. Test both Command keys separately.
- Double-tap and release Right Command, then a bare number within 1.5 seconds moves only the focused window and briefly confirms “Moved [app name] to [workspace name]” with the destination in a highlighted badge, without taking focus. Also check fast input where the number overlaps the second tap: it must move without switching workspaces or raising another window. Command-Shift-3/4/5 still reaches native screenshots.
- Command-comma remains normal in other apps; inside the hub it opens embedded Settings.
- A recorded shortcut applies immediately, survives restart, rejects conflicts, and can be disabled. Escape cancels recording.

Use approved disposable fixtures for assignment tests. Do not move real user windows, reset their configuration, or grant permissions merely to exercise a control.

## Hub and search acceptance

- Verify equal left/right panes, independent scrolling, live-only rows, counts, and readable application icons and titles. Closed saved members remain background matching data and have no visible list.
- Search by app and title. Test no matches, duplicate titles, many rows, and windows opening or closing while the hub is visible.
- Use Up/Down and Tab to select fixtures. Press a workspace number to move immediately, repeat for the next source row, then use 0 to unassign. Counts and source selection update without closing the hub. Command-Z restores the last move.
- Click workspace buttons to move the selected row. Check same-workspace, empty-source, and deleted-workspace handling. Number keys outside the hub remain normal app input.
- Drag fixtures between groups and back to Uncategorized. Verify threshold, cancellation, drop highlighting, and no source-view replacement while dragging. A click activates on release.
- Test Command-S save, Settings navigation, and Escape back to windows. Opening Command-Tab or another switching surface must not leave overlapping panels.
- In compact Command-Tab search, every whitespace-separated keyword must appear in the app name or title, in any order, ignoring case and accents. Partial words match directly; fuzzy abbreviations and misspellings remain available as fallback results. Typo matching allows swapped, missing, extra, and wrong letters, including while typing part of a word. Direct keyword matches rank above fuzzy-only matches. Select the best local direct match when present, otherwise the best external direct match; prefer the current workspace when both sections only have fuzzy matches. Matching windows outside the workspace retain the **Other workspaces** separator, labeled with their actual workspace or Uncategorized. Verify external results remain reachable beyond five visible rows, local priority, multi-keyword queries across app/title, no-local-match cases, clearing the query, and activation without assignment changes.
- Rest the pointer over compact-switcher rows before invoking it. Keyboard selection must remain stable until deliberate pointer movement; verify the hover preference both ways.
- Keep windows in one virtual workspace on different native desktops and displays. Command-Tab must retain its virtual workspace scope and show a fixed-width location column with the desktop number above the monitor name. Check an external display by name, a window spanning displays (largest intersection wins), full-screen windows, and windows assigned to multiple desktops. Verify long labels expose their full text in a tooltip and remain readable in Light and Dark appearances.

Native desktop labels use dynamically loaded, read-only SkyLight queries (`SLSCopyManagedDisplaySpaces` and `SLSCopySpacesForWindows`). Missing symbols or unknown space IDs omit the desktop label; public CG window bounds still provide display labels. Full-screen spaces do not consume desktop numbers. Location metadata is refreshed when the compact switcher opens or changes scope and never changes workspace membership.

Window discovery also reads the app's focused/main window and retains valid cached AX windows when `AXWindows` omits other Spaces. Missing managed WindowServer windows are resolved through a bounded, resumable remote AX token search on the catalog queue. Only root AXWindow elements qualify; background surfaces without a desktop are excluded from recovery. Verify a cold launch on Desktop 3 includes an assigned Paseo window on Desktop 4, and that switching to Desktop 4 keeps the Desktop 3 windows. Close a disposable window and confirm it disappears. `Cmdamn --diagnose-windows` reports discovery/recovery counts and each live window's native ID, workspace, and desktop/monitor without activating windows.

## Settings acceptance

Windows is the only workspace inventory. Click each named group’s name to rename inline (Return saves, Escape cancels); its gear opens optional project/app settings and Delete. No dropdowns are used for these actions. General contains workspace reset and recovery. Settings contains Shortcuts, Saved layouts, and General.

General → **Follow the focused window’s workspace** defaults on. Focus a known assigned window through another app or normal macOS switching: Cmdamn's active scope follows that window. Focus a known unassigned window: scope becomes Uncategorized. This changes scope only, without raising another window or changing membership. Verify disabled following, same-app windows in different workspaces, explicit switches into empty workspaces, unknown/transient windows, and focus changes while Cmdamn owns its UI.

General → Import JSON / Export JSON transfers versioned preferences, workspaces, saved layouts, shortcuts, and project metadata. macOS privacy approvals are excluded. Use isolated fixtures to test validation, round-trip preservation, replacement policy, malformed input, unknown versions, and no mutation after failure. Native acceptance should export, inspect the file, and cancel replacement confirmation unless a real import is explicitly authorized. Shortcuts and the focus-follow checkbox must reflect a successful import.

### Layout save and reset

Named layouts are local snapshots of workspace groups, assignments, app rules, activation state, and project configuration. Saving does not change the arrangement. Restoring replaces it after confirmation without launching or closing windows. Runtime identities stay precise; stale or ambiguous titles must not be guessed.

Test save-name validation, duplicate names, quick-save behavior, persistence, restore cancellation, and deletion confirmation. Use isolated suites for destructive restore/reset assertions. In the real app, verify **Reset all workspaces…** opens a Cancel-default confirmation, then cancel. Reset keeps shortcuts and named layouts; repeated empty reset preserves the recovery snapshot. **Restore last reset** is available only while no new named workspaces exist.

### VS Code projects

A named workspace can store one local folder or SSH folder. Project configuration is independent from window assignment and never creates an all-Code rule.

Validate launch argument construction without opening apps: absolute paths with spaces/metacharacters remain single arguments; SSH folders become encoded `vscode-remote` URIs; invalid paths/aliases fail clearly. Verify old data without metadata still loads and layout/reset/JSON round trips preserve targets.

A real launch test requires authorization for the specific project. Observe the resulting folder and close only the new test window. Leave existing remote windows, authentication, and trust/security prompts to the user.

## Release and diagnosis

Before release, test small/scaled displays, multiple monitors, native Spaces/full-screen windows, contrast/reduced motion, VoiceOver, non-US layouts/IME, many windows, and an unresponsive app. Record failed activation and cancellation-focus behavior.

When removed windows return, inspect an explicit automatic app rule. Individual unassignment must retain its opt-out across restart; stopping auto-add preserves current individual assignments. When CLI scope changes without window activation, check the running GUI and whether distributed notifications were blocked by sandboxing. Neither persisted state nor a visible permission toggle proves AX activation.

Automatic adoption must remember previously observed catalog identities across temporary discovery gaps. A removed window must not be adopted back when focused, including a removal made before the follower's first sample of that window. Model checks cover these cases with isolated fixtures and verify the next preview moves the row to Uncategorized without changing catalog identities.

## Recording evidence

Record commands and exit statuses, installed bundle/signing requirement, process count, starting and ending scope, exact native or physical input, observed selection and activation, display/Space/input layout, and remaining limitations. Keep deterministic, native-automation, and physical evidence distinct.

Save results in the active experiment checkpoint. Historical checkpoints describe earlier behavior; preserve them and explicitly mark superseded decisions in the new handoff.

## Shortcut implementation map

`ShortcutCommand.swift` defines labels, defaults, and behaviors. `ShortcutBinding.swift` parses and matches physical keys. `ShortcutPreferences.swift` persists, migrates, and validates bindings. `ShortcutSettingsView.swift` records/edits them, and `ShortcutChecks.swift` supplies deterministic regressions. Global routing lives in `GlobalShortcutMonitor.swift`; application effects live in `SwitcherController.swift`. Hub-local sorting stays in `WorkspaceOverview.swift` and `OverviewKeyboardState.swift`.

App surfaces use semantic AppKit colors with Settings → General → Appearance selecting System, Light or Dark. The preference applies live and persists across relaunch. The hub and Settings share a persistent sidebar with Windows, Saved layouts, General and Shortcuts, plus grouped recorder rows; the compact save confirmation appears at the lower right without taking focus. The JSON format retains readable shortcut names even though recorder capsules use modifier symbols.

Appearance acceptance: select Dark, inspect General/Shortcuts/hub selection, restart and verify Dark remains selected; test Light and System live, then leave System unless the user prefers another mode. Configuration imports accept optional appearance values system/light/dark, reject other values before writing, and preserve the current appearance for older exports without the field.

Sidebar navigation uses a native source-list NSOutlineView with aligned symbol/text columns. Standard action buttons share NativeTheme.styleButton. All project cards must use adaptive surface colors; inspect a workspace’s gear → Workspace settings after live Light/Dark transitions to catch cached CGColor regressions. Programmatic sidebar routes expand their parent group and synchronize selection; returning to Windows must highlight Windows.

Option-Space resolves the external focused window before activating Cmdamn and selects its matching row, including categorized windows. The Windows root explicitly accepts keyboard focus. Verify a number-key move and Command-Z undo; number keys must remain text during search and inline name editing. Escape cancels name editing before dismissing the hub.
