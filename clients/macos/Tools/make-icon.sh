#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
android=../android/app/src/main/res/drawable-nodpi
mkdir -p .build Artwork "$android"
stage=$(mktemp -d .build/artwork.XXXXXXXX)
mkdir "$stage/Thoth.iconset"
swift Tools/DrawIcon.swift "$stage/Thoth.iconset" "$android/thoth.png"
iconutil -c icns "$stage/Thoth.iconset" -o "$stage/Thoth.icns"
cp "$stage/Thoth.icns" Artwork/
cp "$stage/Thoth.iconset/icon_512x512.png" Artwork/Thoth.png
