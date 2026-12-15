# Cmdamn

Native AppKit app targeting macOS 14+ and Swift 6.2+. Keep framework-independent behavior in `Sources/CmdamnCore`.

## Switcher invariants

- Command-Tab is the unified entry point. Tab/Shift-Tab cycles windows, Left/Right previews workspaces, Up/Down selects windows, typing searches, releasing Command opens the selection, and Escape cancels. Option-Tab is disabled by default; preserve custom bindings and one-time migrations.
- Keep the panel at 520 × 368 points, reduced only to fit the display. Workspace counts, empty states, search, and long paths must not resize it or move its tabs/footer. Truncate long paths inside their rows and retain full-text tooltips.
- Browsing must not activate windows or change the active workspace before commit. Retain cross-workspace search results and safe handling of empty workspaces and no-match searches.
- Reuse `WorkspacePreviewCache` and cached rows/icons/tabs. Do not resolve membership, discover windows, or query desktop/monitor metadata on each arrow press. Invalidate membership when window identities or workspace definitions change; refresh ordering when recency changes.
- Keep activation and focus reads independent of discovery/recovery. Preserve generation checks for rapid shortcut releases and revision checks that prevent stale observations from overwriting newer recency. Never guess a target from an ambiguous title.

## Verification

For code changes, run:

```sh
swift build --product cmdamn
swift run cmdamn-core-check
.build/debug/cmdamn workspace self-check
git diff --check
```

Use isolated UserDefaults suites for model checks. Automated routing/rendering checks do not prove physical keyboard timing or native activation latency. See [development and testing](docs/guides/development-testing.md) for native acceptance and writable-cache build options.

## Install and release

- Install local changes with `./scripts/dev-install.sh`; it rebuilds, verifies the stable signing identity, and starts one instance.
- To publish, commit source changes on `main`, then run `./scripts/release.sh --install`. The script chooses the next preview, checks/builds/verifies artifacts, updates and commits version links, pushes the tag, waits for GitHub, and verifies public downloads and the download page.
- Use `./scripts/release.sh --dry-run` for an offline plan and `./scripts/release.sh --resume <tag>` after an interruption following the tag push. Never overwrite an existing public tag or release asset.
- Curated notes belong under `## New in <new tag>` in `RELEASE_NOTES.md`, committed before publishing; otherwise the script generates notes from commit subjects. Keep authentication scoped to the release process without changing the active GitHub account.
- For release-script changes, also run `bash -n scripts/release.sh` and its dry run. See [distribution](docs/guides/distribution.md) for the full workflow.
