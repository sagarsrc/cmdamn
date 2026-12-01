#!/bin/sh
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=${1:-}
case "$version" in
    v[0-9]*.[0-9]*.[0-9]*) ;;
    *) echo 'Usage: scripts/build-release.sh v0.1.0-preview.1 --preview' >&2; exit 1 ;;
esac
case "$version" in *[!a-zA-Z0-9.-]*) echo 'Invalid version' >&2; exit 1 ;; esac
preview=${2:-}
identity=${CMDAMN_SIGN_IDENTITY:--}
if [ "$identity" = "-" ] && [ "$preview" != "--preview" ]; then
    echo 'No Developer ID identity. Pass --preview to build an explicitly unnotarized preview.' >&2
    exit 1
fi

output="$project_root/dist/release/$version"
app="$output/Cmdamn.app"
mkdir -p "$output"
CONFIGURATION=release CMDAMN_UNIVERSAL=1 CMDAMN_APP_ROOT="$app" \
    CMDAMN_VERSION="$(printf %s "${version#v}" | cut -d- -f1)" "$project_root/scripts/build-local-app.sh"
architectures=$(lipo -archs "$app/Contents/MacOS/Cmdamn")
for architecture in arm64 x86_64; do
    case " $architectures " in
        *" $architecture "*) ;;
        *) echo "Universal binary is missing $architecture" >&2; exit 1 ;;
    esac
done

if [ -n "${CMDAMN_NOTARY_PROFILE:-}" ]; then
    [ "$identity" != "-" ] || { echo 'Notarization requires Developer ID signing.' >&2; exit 1; }
    ditto -c -k --keepParent "$app" "$output/notarize.zip"
    xcrun notarytool submit "$output/notarize.zip" --keychain-profile "$CMDAMN_NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    rm "$output/notarize.zip"
fi

name="Cmdamn-$version-universal"
ditto -c -k --keepParent "$app" "$output/$name.zip"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cmdamn-dmg.XXXXXX")
trap 'rm -rf "$staging"' EXIT HUP INT TERM
ditto "$app" "$staging/Cmdamn.app"
ln -s /Applications "$staging/Applications"
cp "$project_root/LICENSE" "$staging/LICENSE.txt"
cat > "$staging/Install.txt" <<'EOF'
CMDAMN — INSTALLATION

1. Drag Cmdamn.app to Applications.
2. Eject this disk image and open Cmdamn from Applications.
3. Allow Accessibility access when setup asks. Cmdamn uses it to read and focus windows.
4. Press Option-Space to organize windows. Command-Tab switches workspace windows.

This preview is not signed with Apple Developer ID or notarized by Apple.
If macOS blocks it, attempt to open it, then go to System Settings > Privacy &
Security > Open Anyway. Use that exception only if you trust this download.
No global security changes or quarantine-removal commands are needed.

Source, checksums and updates: https://github.com/sagarsrc/cmdamn
License: Apache-2.0. No warranty.
EOF
rm -f "$output/$name.dmg"
hdiutil create -volname "Cmdamn ${version#v}" -srcfolder "$staging" -ov -format UDZO "$output/$name.dmg"
if [ "$identity" != "-" ]; then
    codesign --sign "$identity" --timestamp "$output/$name.dmg"
fi
if [ -n "${CMDAMN_NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$output/$name.dmg" --keychain-profile "$CMDAMN_NOTARY_PROFILE" --wait
    xcrun stapler staple "$output/$name.dmg"
fi
cp "$project_root/scripts/install.sh" "$output/install.sh"
cd "$output"
shasum -a 256 "$name.dmg" "$name.zip" install.sh > SHA256SUMS
hdiutil verify "$name.dmg"
printf '\nRelease artifacts: %s\n' "$output"
