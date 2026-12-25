#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
android=../android/app/src/main/res/drawable-nodpi
mkdir -p .build Artwork "$android"
stage=$(mktemp -d .build/artwork.XXXXXXXX)
mkdir "$stage/Inkblot.iconset"
swift Tools/DrawIcon.swift "$stage/Inkblot.iconset" "$android/inkblot.png"
iconutil -c icns "$stage/Inkblot.iconset" -o "$stage/Inkblot.icns"
cp "$stage/Inkblot.icns" Artwork/
cp "$stage/Inkblot.iconset/icon_512x512.png" Artwork/Inkblot.png
