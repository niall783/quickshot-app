#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/compile.sh
app_dir="$PWD/dist/Quickshot.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp .build/native/Quickshot "$app_dir/Contents/MacOS/Quickshot"
# Build every standard and Retina icon representation from the committed master.
icon_tmp=$(mktemp -d "${TMPDIR:-/tmp}/quickshot-icon.XXXXXX")
trap 'rm -rf "$icon_tmp"' EXIT
icon_set="$icon_tmp/Quickshot.iconset"
mkdir -p "$icon_set"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/Quickshot-icon.png --out "$icon_set/icon_${size}x${size}.png" >/dev/null
  retina_size=$((size * 2))
  sips -z "$retina_size" "$retina_size" Resources/Quickshot-icon.png --out "$icon_set/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icon_set" -o "$app_dir/Contents/Resources/Quickshot.icns"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Quickshot</string>
<key>CFBundleIdentifier</key><string>com.quickshot.app</string>
<key>CFBundleName</key><string>Quickshot</string>
<key>CFBundleDisplayName</key><string>Quickshot</string>
<key>CFBundleIconFile</key><string>Quickshot</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.0</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSScreenCaptureUsageDescription</key><string>Quickshot captures the region or window you choose so you can annotate it.</string>
</dict></plist>
PLIST
codesign --force --sign - "$app_dir"
codesign --verify --strict "$app_dir"
printf '%s\n' "$app_dir"
