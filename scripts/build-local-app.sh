#!/bin/sh
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
configuration=${CONFIGURATION:-debug}
app_root=${CMDAMN_APP_ROOT:-"$project_root/dist/Cmdamn.app"}
bundle_identifier=${CMDAMN_BUNDLE_ID:-com.sagarsarkale.cmdamn}
designated_requirement="=designated => identifier \"$bundle_identifier\""
contents="$app_root/Contents"

cd "$project_root"
set -- -c "$configuration"
if [ "${CMDAMN_UNIVERSAL:-0}" = "1" ]; then
    set -- "$@" --arch arm64 --arch x86_64
fi
swift build "$@" --product cmdamn

executable=$(swift build "$@" --show-bin-path)/cmdamn

mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$project_root/LICENSE" "$contents/Resources/LICENSE.txt"
cp "$project_root/NOTICE" "$contents/Resources/NOTICE.txt"
cp "$project_root/Packaging/Info.plist" "$contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$bundle_identifier" "$contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "${CMDAMN_VERSION:-0.1.0}" "$contents/Info.plist"
plutil -replace CFBundleVersion -string "${CMDAMN_BUILD_NUMBER:-1}" "$contents/Info.plist"
cp "$executable" "$contents/MacOS/Cmdamn"
chmod 755 "$contents/MacOS/Cmdamn"

iconset="$project_root/.build/Cmdamn.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$project_root/Packaging/Cmdamn.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    sips -z "$retina_size" "$retina_size" "$project_root/Packaging/Cmdamn.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$contents/Resources/Cmdamn.icns"

identity=${CMDAMN_SIGN_IDENTITY:--}
if [ "$identity" = "-" ]; then
    codesign --force --sign - --requirements "$designated_requirement" "$app_root"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app_root"
fi
codesign --verify --deep --strict "$app_root"

echo "$app_root"
