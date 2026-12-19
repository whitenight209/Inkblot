#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build
dir="$(mktemp -d "${TMPDIR:-/tmp}/InkblotDemo.XXXXXXXX")"
touch "$dir/.demo" "$dir/.regression"
.build/debug/Inkblot --demo "$dir" --regression "$@" 2>&1 | tee "$dir/run.log"
if grep -q "reentrant operation" "$dir/run.log"; then exit 20; fi
cp "$dir/Library.json" "$dir/restart-copy.json"
.build/debug/Inkblot --demo "$dir" --regression --check-reload "$@" 2>&1 | tee "$dir/reopened.log"
cmp "$dir/Library.json" "$dir/restart-copy.json"
if grep -q "reentrant operation" "$dir/reopened.log"; then exit 20; fi
