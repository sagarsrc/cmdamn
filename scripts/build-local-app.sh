#!/bin/sh
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
configuration=${CONFIGURATION:-debug}
app_root=${CMDAMN_APP_ROOT:-"$project_root/dist/Cmdamn.app"}
bundle_identifier=${CMDAMN_BUNDLE_ID:-com.sagarsarkale.cmdamn}
designated_requirement="=designated => identifier \"$bundle_identifier\""
contents="$app_root/Contents"

cd "$project_root"
swift build -c "$configuration" --product cmdamn

executable=$(swift build -c "$configuration" --show-bin-path)/cmdamn

mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$project_root/Packaging/Info.plist" "$contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$bundle_identifier" "$contents/Info.plist"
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

codesign --force --deep --sign - --requirements "$designated_requirement" "$app_root"
codesign --verify --deep --strict "$app_root"

echo "$app_root"
