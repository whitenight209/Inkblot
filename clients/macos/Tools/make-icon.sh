#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build Artwork
stage=$(mktemp -d .build/artwork.XXXXXXXX)
mkdir "$stage/Inkblot.iconset"
swift Tools/DrawIcon.swift "$stage/Inkblot.iconset"
iconutil -c icns "$stage/Inkblot.iconset" -o "$stage/Inkblot.icns"
cp "$stage/Inkblot.icns" Artwork/
cp "$stage/Inkblot.iconset/icon_512x512.png" Artwork/Inkblot.png
