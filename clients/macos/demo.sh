#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -x dist/Inkblot.app/Contents/MacOS/Inkblot ]]; then ./build.sh; fi
if [[ $# -eq 0 ]]; then
    dir="$(mktemp -d "${TMPDIR:-/tmp}/InkblotDemo.XXXXXXXX")"
    touch "$dir/.demo"
else
    dir="$1"
    [[ -f "$dir/.demo" && "$(basename "$dir")" == InkblotDemo.* ]] || exit 1
fi
echo "$dir"
open -n "$PWD/dist/Inkblot.app" --args --demo "$dir"
