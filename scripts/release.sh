#!/bin/bash
# Publish a new preview from committed main; never overwrites public assets.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: ./scripts/release.sh [vX.Y.Z-preview.N] [--install] [--dry-run]
       ./scripts/release.sh --resume vX.Y.Z-preview.N

With no version, increment the installer’s preview number.
Commit your source changes first. This command checks/builds the universal app,
updates download links and release notes, commits those version updates, pushes
main and an annotated tag, waits for GitHub, and verifies the public downloads.

  --install    Rebuild and restart the local development app before publishing.
  --dry-run    Print the release plan without changing files or contacting GitHub.
  --resume TAG Wait for an already-pushed tag and verify its release/downloads.

Release notes are generated from commit subjects unless RELEASE_NOTES.md already
has a “New in <new version>” section. CMDAMN_GH_ACCOUNT selects a saved gh account;
otherwise the repository owner's saved account is used when available. The active
gh account is not changed. An existing GH_TOKEN takes priority.
EOF
}
fail() { printf 'Release failed: %s\n' "$*" >&2; exit 1; }
version=''
install_local=0
dry_run=0
resume=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        --install) install_local=1 ;;
        --dry-run) dry_run=1 ;;
        --resume)
            [ "$#" -ge 2 ] || fail '--resume needs a tag.'
            resume=1; version=$2; shift ;;
        v*) [ -z "$version" ] || fail 'Provide one version.'; version=$1 ;;
        *) fail "Unknown argument: $1" ;;
    esac
    shift
done
[ "$resume" -eq 0 ] || [ "$install_local" -eq 0 ] || fail '--resume does not install a checkout that may differ from the release.'
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_root"
current=$(python3 - <<'PY'
import re
from pathlib import Path
print(re.search(r'version=\$\{CMDAMN_VERSION:-(v[^}]+)\}', Path('scripts/install.sh').read_text()).group(1))
PY
)
if [ -z "$version" ]; then
    version=$(python3 - "$current" <<'PY'
import re, sys
m = re.fullmatch(r'(v\d+\.\d+\.\d+-preview\.)(\d+)', sys.argv[1])
if not m: raise SystemExit('Installer does not contain a preview version; provide one explicitly.')
print(m[1] + str(int(m[2]) + 1))
PY
)
fi
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-preview\.[0-9]+$ ]] || fail 'Use a version such as v0.1.0-preview.4.'
remote=$(git remote get-url origin)
repo=$(python3 - "$remote" <<'PY'
import re, sys
m = re.fullmatch(r'(?:https://github\.com/|git@github\.com:)([^/]+/[^/]+?)(?:\.git)?/?', sys.argv[1])
if not m: raise SystemExit('origin must point to a GitHub repository over HTTPS or SSH.')
print(m[1])
PY
)
owner=${repo%%/*}
repo_name=${repo#*/}
if [ "$dry_run" -eq 1 ]; then
    printf 'Repository: %s\nCurrent version: %s\nNew preview: %s\n' "$repo" "$current" "$version"
    if [ "$resume" -eq 1 ]; then
        printf 'Plan: wait for existing tag; verify downloads and download page.\n'
    else
        printf 'Plan: require committed main; check GitHub access; update version links/notes; run checks; build/verify universal DMG; '
        [ "$install_local" -eq 0 ] || printf 'install locally; '
        printf 'commit version updates; push main/tag; wait for release and Pages; verify public checksums.\n'
    fi
    exit 0
fi
for command in gh swift python3 codesign hdiutil lipo curl shasum; do
    command -v "$command" >/dev/null || fail "Install required command: $command"
done
# Scope owner credentials to this process. Never alter the user's active gh account.
if [ -z "${GH_TOKEN:-}" ]; then
    task_release_token=$(gh auth token --hostname github.com --user "${CMDAMN_GH_ACCOUNT:-$owner}" 2>/dev/null || true)
    if [ -n "$task_release_token" ]; then export GH_TOKEN="$task_release_token"; fi
    unset task_release_token
fi
permission=$(gh repo view "$repo" --json viewerPermission --jq .viewerPermission)
case "$permission" in ADMIN|MAINTAIN|WRITE) ;; *) fail "The authenticated GitHub account cannot publish to $repo. Set CMDAMN_GH_ACCOUNT to a saved account with write access." ;; esac
# Use the same credentials for HTTPS pushes without changing Git's stored helpers.
git_authenticated() { git -c credential.helper= -c 'credential.helper=!gh auth git-credential' "$@"; }
task_release_tmp=$(mktemp -d "${TMPDIR:-/tmp}/cmdamn-release.XXXXXX")
task_release_mounted=0
cleanup() {
    if [ "$task_release_mounted" -eq 1 ]; then hdiutil detach "$task_release_tmp/mount" >/dev/null 2>&1 || true; fi
    rm -rf "$task_release_tmp"
}
trap cleanup EXIT

if [ "$resume" -eq 0 ]; then
    [ "$(git branch --show-current)" = main ] || fail 'Switch to main before publishing.'
    [ -z "$(git status --porcelain)" ] || fail 'Commit your source changes first; only release version files are committed automatically.'
    git_authenticated fetch origin main --tags
    git merge-base --is-ancestor origin/main HEAD || fail 'main has remote changes; reconcile them before publishing.'
    if git show-ref --verify --quiet "refs/tags/$version"; then fail "$version already exists. Use --resume $version to verify it, or choose a new version."; fi
    previous=$(git describe --tags --abbrev=0 --match 'v*-preview.*' 2>/dev/null || true)
    python3 - "$current" "$version" "$previous" <<'PY'
from pathlib import Path
import re, subprocess, sys
old, new, previous = sys.argv[1:]
for name in ['README.md', 'docs/guides/distribution.md', 'scripts/install.sh', 'website/index.html']:
    path = Path(name)
    path.write_text(path.read_text().replace(old, new))
path = Path('RELEASE_NOTES.md')
text = path.read_text()
if f'## New in {new}\n' not in text:
    revision = f'{previous}..HEAD' if previous else 'HEAD'
    subjects = subprocess.check_output(['git', 'log', revision, '--format=- %s'], text=True).strip()
    section = f'## New in {new}\n\n{subjects or "- Updated preview build."}\n\n'
    if re.search(r'^## New in .+\n', text, re.M):
        text = re.sub(r'^## New in .+?\n.*?(?=^## |\Z)', lambda _: section, text, count=1, flags=re.M | re.S)
    else:
        text = text.replace('## Install', section + '## Install', 1)
    path.write_text(text)
PY
    git diff --check
    sh -n scripts/build-local-app.sh scripts/build-release.sh scripts/install.sh scripts/dev-install.sh
    bash -n scripts/release.sh
    swift build --product cmdamn
    swift run cmdamn-core-check
    .build/debug/cmdamn workspace self-check
    ./scripts/build-release.sh "$version" --preview
    output="$project_root/dist/release/$version"
    (cd "$output" && shasum -a 256 -c SHA256SUMS)
    mkdir "$task_release_tmp/mount"
    hdiutil attach -readonly -nobrowse -mountpoint "$task_release_tmp/mount" "$output/Cmdamn-$version-universal.dmg"
    task_release_mounted=1
    codesign --verify --deep --strict "$task_release_tmp/mount/Cmdamn.app"
    architectures=$(lipo -archs "$task_release_tmp/mount/Cmdamn.app/Contents/MacOS/Cmdamn")
    [[ " $architectures " == *' arm64 '* && " $architectures " == *' x86_64 '* ]] || fail 'DMG app is not universal.'
    hdiutil detach "$task_release_tmp/mount"
    task_release_mounted=0
    if [ "$install_local" -eq 1 ]; then ./scripts/dev-install.sh; fi
    git add README.md RELEASE_NOTES.md docs/guides/distribution.md scripts/install.sh website/index.html
    git commit -m "docs: prepare $version release"
    git_authenticated push origin main
    git tag -a "$version" -m "Cmdamn $version"
    git_authenticated push origin "$version"
fi

printf '\nWaiting for %s. If interrupted, resume with: ./scripts/release.sh --resume %s\n' "$version" "$version"
run_id=''
for attempt in $(seq 1 30); do
    run_id=$(gh run list --repo "$repo" --workflow release.yml --branch "$version" --limit 1 --json databaseId --jq '.[0].databaseId // empty')
    [ -z "$run_id" ] || break
    sleep 2
done
[ -n "$run_id" ] || fail "No release workflow appeared for $version; inspect GitHub Actions, then use --resume $version."
gh run watch "$run_id" --repo "$repo" --exit-status --interval 15
release_commit=$(gh api "repos/$repo/commits/$version" --jq .sha)
# The version-link update also triggers the download-page deployment.
page_run=$(gh run list --repo "$repo" --workflow pages.yml --commit "$release_commit" --limit 1 --json databaseId --jq '.[0].databaseId // empty')
if [ -n "$page_run" ]; then gh run watch "$page_run" --repo "$repo" --exit-status --interval 15; fi
mkdir "$task_release_tmp/download"
gh release download "$version" --repo "$repo" --dir "$task_release_tmp/download" \
    --pattern '*.dmg' --pattern '*.zip' --pattern SHA256SUMS --pattern install.sh
(cd "$task_release_tmp/download" && shasum -a 256 -c SHA256SUMS)
site=${CMDAMN_DOWNLOAD_PAGE:-"https://$owner.github.io/$repo_name/"}
curl --fail --location --silent --show-error --retry 3 --max-time 30 "$site?release=$version" -o "$task_release_tmp/page.html"
python3 - "$task_release_tmp/page.html" "$version" <<'PY'
from pathlib import Path
import sys
if f'/releases/download/{sys.argv[2]}/' not in Path(sys.argv[1]).read_text():
    raise SystemExit('Release published, but the download page is not current yet. Retry --resume after Pages finishes.')
PY
printf '\nPublished and verified: https://github.com/%s/releases/tag/%s\n' "$repo" "$version"
