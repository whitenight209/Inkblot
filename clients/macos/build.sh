#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${INKBLOT_CORE_READY:-0} != 1 ]]; then ../../core/build.sh; fi
swift build -c release
app="${OUTPUT_DIR:-dist}/Inkblot.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Inkblot" "$app/Contents/MacOS/"
cp Artwork/Inkblot.icns "$app/Contents/Resources/Inkblot.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Inkblot</string>
<key>CFBundleDisplayName</key><string>Inkblot</string>
<key>CFBundleExecutable</key><string>Inkblot</string>
<key>CFBundleIconFile</key><string>Inkblot.icns</string>
<key>CFBundleIdentifier</key><string>local.inkblot.native</string>
<key>CFBundleVersion</key><string>14</string>
<key>CFBundleShortVersionString</key><string>0.0.14</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
