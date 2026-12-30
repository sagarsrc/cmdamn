#!/bin/sh
# Download this file, inspect it, then run: sh install.sh
# Installs in ~/Applications without sudo. Does not alter Gatekeeper or permissions.
set -eu

version=${CMDAMN_VERSION:-v0.1.0-preview.10}
destination=${CMDAMN_INSTALL_DIR:-"$HOME/Applications"}
case "$version" in v[0-9]*.[0-9]*.[0-9]*) ;; *) echo 'Invalid CMDAMN_VERSION' >&2; exit 1 ;; esac
case "$version" in *[!a-zA-Z0-9.-]*) echo 'Invalid CMDAMN_VERSION' >&2; exit 1 ;; esac
[ "$(uname -s)" = Darwin ] || { echo 'Cmdamn requires macOS.' >&2; exit 1; }
os_major=$(sw_vers -productVersion | cut -d. -f1)
[ "$os_major" -ge 14 ] || { echo 'Cmdamn requires macOS 14 or newer.' >&2; exit 1; }
if pgrep -x Cmdamn >/dev/null 2>&1; then
    echo 'Quit Cmdamn before installing an update.' >&2
    exit 1
fi
archive="Cmdamn-$version-universal.zip"
base="https://github.com/sagarsrc/cmdamn/releases/download/$version"
temporary=$(mktemp -d "${TMPDIR:-/tmp}/cmdamn-install.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM
cd "$temporary"
curl --fail --location --http1.1 --connect-timeout 15 --max-time 180 --retry 2 --proto '=https' --tlsv1.2 "$base/$archive" -o "$archive"
curl --fail --location --http1.1 --connect-timeout 15 --max-time 180 --retry 2 --proto '=https' --tlsv1.2 "$base/SHA256SUMS" -o SHA256SUMS
awk -v file="$archive" '$2 == file { print; found=1 } END { if (!found) exit 1 }' SHA256SUMS > archive.sha256
shasum -a 256 -c archive.sha256
ditto -x -k "$archive" unpacked
codesign --verify --deep --strict unpacked/Cmdamn.app
mkdir -p "$destination"
# Keep a recoverable copy when updating an existing installation.
if [ -e "$destination/Cmdamn.app" ]; then
    backup="$destination/Cmdamn-backup-$(date +%Y%m%d%H%M%S).app"
    [ ! -e "$backup" ] || { echo 'Backup already exists; retry in a moment.' >&2; exit 1; }
    mv "$destination/Cmdamn.app" "$backup"
fi
ditto unpacked/Cmdamn.app "$destination/Cmdamn.app"
printf '\nInstalled %s to %s/Cmdamn.app\n' "$version" "$destination"
echo 'Preview: not Apple-notarized. If blocked, use System Settings > Privacy & Security > Open Anyway.'
echo 'Open Cmdamn and grant Accessibility access to enable switching.'
